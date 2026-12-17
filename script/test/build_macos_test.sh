#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fixture_dir="$(mktemp -d)"
trap 'rm -rf "$fixture_dir"' EXIT

app_root="$fixture_dir/app-root"
desktop_dir="$app_root/tools/desktop-app"
mkdir -p "$app_root/app/assets/builds" "$app_root/public/assets" \
  "$app_root/.claude" "$app_root/coverage" "$desktop_dir/vendor/ruby"

cat > "$app_root/.gitignore" <<'EOF'
/public/assets
/app/assets/builds/*
!/app/assets/builds/.keep
/.claude
/coverage
EOF
printf '%s\n' 'tracked app file' > "$app_root/README.md"
: > "$app_root/app/assets/builds/.keep"
printf '%s\n' '{"application.js":{"digested_path":"application-test.js"},"application.js.map":{"digested_path":"application-test.js.map"}}' \
  > "$app_root/public/assets/.manifest.json"
printf '%s\n' 'compiled JavaScript' > "$app_root/app/assets/builds/application.js"
printf '%s\n' 'digested JavaScript' > "$app_root/public/assets/application-test.js"
printf '%s\n' 'release-machine secret' > "$app_root/.claude/settings.json"
printf '%s\n' 'ignored coverage' > "$app_root/coverage/index.html"
printf '%s\n' 'vendored ruby' > "$desktop_dir/vendor/ruby/README"

excluded=(
  public/assets/application-test.js.map
  app/assets/builds/application.js.map
  tools/desktop-app/vendor/bundle/ruby/3.4.0/cache/example.gem
  tools/desktop-app/vendor/ruby/share/ri/index
  proxy/node/include/node.h
  proxy/node_modules/node-pty/prebuilds/win32-arm64/pty.node
  proxy/node_modules/node-pty/prebuilds/win32-x64/pty.pdb
  proxy/node_modules/example/index.js.map
  proxy/node_modules/example/index.d.ts.map
)
retained=(
  tools/desktop-app/vendor/bundle/ruby/3.4.0/gems/example/lib/example.rb
  proxy/node/bin/node
  proxy/node_modules/node-pty/prebuilds/darwin-arm64/pty.node
  proxy/node_modules/example/index.js
)
for file in "${excluded[@]}" "${retained[@]}"; do
  source_file="$app_root/${file/#proxy\//tools/desktop-app/vendor/proxy/}"
  mkdir -p "$(dirname "$source_file")"
  touch "$source_file"
done

git -C "$app_root" init --quiet
git -C "$app_root" add .gitignore README.md app/assets/builds/.keep

"$PROJECT_ROOT/tools/desktop-app/scripts/stage-app-tree.sh" "$app_root" "$desktop_dir"

staging="$desktop_dir/staging/app"
[[ -f "$staging/README.md" ]] || { echo "tracked source was not staged" >&2; exit 1; }
[[ -f "$staging/public/assets/.manifest.json" ]] || { echo "asset manifest was not staged" >&2; exit 1; }
[[ -f "$staging/public/assets/application-test.js" ]] || { echo "digested asset was not staged" >&2; exit 1; }
[[ ! -e "$staging/app/assets/builds/application.js" ]]
[[ ! -e "$staging/tools/desktop-app/vendor/proxy" ]]
for file in "${excluded[@]}"; do
  [[ ! -e "$staging/$file" ]] || { echo "unexpected $file" >&2; exit 1; }
done
for file in "${retained[@]}"; do
  [[ -f "$staging/$file" ]] || { echo "missing $file" >&2; exit 1; }
done
node -e 'require("node:assert").deepStrictEqual(require(process.argv[1]), {
  "application.js": { digested_path: "application-test.js" }
})' "$staging/public/assets/.manifest.json"
grep -q 'application.js.map' "$app_root/public/assets/.manifest.json"
[[ -f "$staging/tools/desktop-app/vendor/ruby/README" ]] || { echo "vendored Ruby was not staged" >&2; exit 1; }
[[ ! -e "$staging/.claude/settings.json" ]] || { echo "ignored credential was staged" >&2; exit 1; }
[[ ! -e "$staging/coverage/index.html" ]] || { echo "ignored coverage was staged" >&2; exit 1; }

rm "$app_root/public/assets/application-test.js"
if "$PROJECT_ROOT/tools/desktop-app/scripts/stage-app-tree.sh" "$app_root" "$desktop_dir" 2>"$fixture_dir/error"; then
  echo "staging accepted a missing manifest asset" >&2
  exit 1
fi
grep -q "Missing desktop asset: application.js" "$fixture_dir/error"

echo "build_macos_test: passed"
