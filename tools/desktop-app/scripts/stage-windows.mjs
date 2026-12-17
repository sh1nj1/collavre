import { cpSync, existsSync, globSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs"
import { basename, join } from "node:path"

export function stageWindows(root) {
  const stage = join(root, "tools/desktop-app/staging/app")
  // Desktop serves Propshaft's digested assets. Leave app/assets/builds in the checkout.
  const assets = join(stage, "public/assets")
  const source = realpathSync(join(root, "public/assets"))
  const file = join(source, ".manifest.json")
  cpSync(source, assets, {
    recursive: true,
    filter: path => path !== file && !path.endsWith(".map")
  })
  const manifest = JSON.parse(readFileSync(file, "utf8"))
  for (const [name, { digested_path: path }] of Object.entries(manifest)) {
    if (path.endsWith(".map")) {
      delete manifest[name]
    } else if (!existsSync(join(assets, path))) {
      throw new Error("Missing desktop asset: " + name)
    }
  }
  writeFileSync(join(assets, ".manifest.json"), JSON.stringify(manifest), { flag: "wx" })

  // Only touch the staged copy. Keep installed gems and the x64 PTY runtime.
  const vendor = join(stage, "tools/desktop-app/vendor")
  rmSync(join(vendor, "ruby/share/ri"), { recursive: true, force: true })
  for (const archive of globSync("bundle/ruby/*/cache/*.gem", { cwd: vendor })) {
    rmSync(join(vendor, archive))
  }

  const modules = join(stage, "proxy/node_modules")
  for (const dir of globSync("node-pty/prebuilds/*", { cwd: modules })) {
    if (basename(dir) !== "win32-x64") {
      rmSync(join(modules, dir), { recursive: true })
    }
  }
  for (const file of globSync(["**/*.js.map", "**/*.d.ts.map", "node-pty/**/*.pdb"], { cwd: modules })) {
    rmSync(join(modules, file))
  }
}

if (import.meta.main) stageWindows(process.cwd())
