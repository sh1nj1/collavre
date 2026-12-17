#!/usr/bin/env bash
# Stage the files that the desktop app needs without copying arbitrary ignored
# files from the release checkout. Generated asset outputs are intentional
# untracked inputs: Rails resolves them in production through the manifest.
set -euo pipefail

if (($# != 2)); then
  echo "usage: $0 APP_ROOT DESKTOP_DIR" >&2
  exit 64
fi

APP_ROOT="$1"
DESKTOP_DIR="$2"
STAGING="$DESKTOP_DIR/staging/app"

rm -rf "$DESKTOP_DIR/staging"
mkdir -p "$STAGING"

# Stage only Git-tracked application files. An exclusion list inevitably misses
# newly ignored files (including developer credentials), while this allowlist
# keeps release-machine state out of the signed application by construction.
git -C "$APP_ROOT" ls-files -z | \
  rsync -a --from0 --files-from=- "$APP_ROOT/" "$STAGING/"

# Keep the packaged runtime on its bundled Bundler. A self-restart to match
# the lockfile can misquote the Ruby executable path inside a macOS app bundle.
mkdir -p "$STAGING/.bundle"
printf '%s\n' '---' 'BUNDLE_VERSION: "system"' > "$STAGING/.bundle/config"

# Desktop uses Propshaft's static manifest. Keep only the digested assets,
# leaving the intermediate app/assets/builds output in the build checkout.
mkdir -p "$STAGING/public/assets"
rsync -a --exclude '*.map' "$APP_ROOT/public/assets/" "$STAGING/public/assets/"
node - "$STAGING/public/assets" <<'JS'
const fs = require("node:fs");
const path = require("node:path");
const assets = process.argv[2];
const file = path.join(assets, ".manifest.json");
const manifest = JSON.parse(fs.readFileSync(file, "utf8"));
for (const [name, entry] of Object.entries(manifest)) {
  if (entry.digested_path.endsWith(".map")) {
    delete manifest[name];
  } else if (!fs.existsSync(path.join(assets, entry.digested_path))) {
    throw new Error("Missing desktop asset: " + name);
  }
}
fs.writeFileSync(file, JSON.stringify(manifest));
JS

# Installed gems are already present. Skip downloaded archives and RI docs.
mkdir -p "$STAGING/tools/desktop-app/vendor"
rsync -a --exclude '/proxy/' --exclude '/bundle/ruby/*/cache/*.gem' \
  --exclude '/ruby/share/ri/' \
  "$DESKTOP_DIR/vendor/" "$STAGING/tools/desktop-app/vendor/"

# Native modules are built before staging. Keep the runtime and macOS
# prebuilds, without Node headers, Windows binaries or JS source maps.
mkdir -p "$STAGING/proxy"
rsync -a --exclude '/node/include/' --exclude 'node-pty/prebuilds/win32-*/' \
  --exclude '*.js.map' --exclude '*.d.ts.map' \
  "$DESKTOP_DIR/vendor/proxy/" "$STAGING/proxy/"

# Rails creates runtime files below Rails.root/tmp when starting the server.
# The app bundle is read-only once distributed, so the directory itself must
# already exist in the staged app even though its contents stay excluded.
mkdir -p "$STAGING/tmp/pids"

# tauri-build opens every staged file to bundle it as a resource; if any file is
# not owner-readable the resource walk aborts with EACCES. A mode-only `chmod -R`
# is not enough: on a managed/corporate Mac the checkout can carry inherited ACLs
# (and rarely file flags) that deny owner access and SURVIVE chmod's mode bits, so
# the walk still fails after a mode fix. Strip ACLs and flags first, then normalize
# mode — those three are the only things that can deny owner read. The staging tree
# is a throwaway copy that becomes read-only .app resources, so this is safe.
chmod -RN "$STAGING"                              # drop inherited/explicit ACLs
chflags -R nouchg "$STAGING" 2>/dev/null || true  # clear immutable flags if present
chmod -R u+rwX "$STAGING"                          # normalize POSIX mode bits
