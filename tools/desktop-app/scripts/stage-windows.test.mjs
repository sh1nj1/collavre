import { execFileSync } from "node:child_process"
import assert from "node:assert/strict"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { dirname, join } from "node:path"
import test from "node:test"
import { stageWindows } from "./stage-windows.mjs"

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), "desktop-"))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  mkdirSync(join(root, "public"))
  mkdirSync(join(root, "compiled"))
  symlinkSync(join(root, "compiled"), join(root, "public/assets"), "junction")
  return root
}

function put(path, content = "") {
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, content)
}

test("stage only runtime assets, installed gems and Windows x64 PTY binaries", t => {
  const root = fixture(t)
  const stage = join(root, "tools/desktop-app/staging/app")
  const manifest = {
    "app.js": { digested_path: "app-1.js", integrity: "hash" },
    "app.js.map": { digested_path: "app-2.js.map" }
  }
  put(join(root, "public/assets/.manifest.json"), JSON.stringify(manifest))
  put(join(root, "public/assets/app-1.js"))
  put(join(root, "public/assets/app-2.js.map"))
  put(join(root, "app/assets/builds/app.js"))

  const vendor = "tools/desktop-app/vendor"
  const modules = "proxy/node_modules"
  const pty = modules + "/node-pty/prebuilds"
  const keep = [
    vendor + "/bundle/ruby/3.4.0/gems/example/lib/example.rb",
    vendor + "/ruby/share/locale/en",
    pty + "/win32-x64/conpty.node", pty + "/win32-x64/conpty/conpty.dll",
    pty + "/win32-x64/winpty-agent.exe", modules + "/proxy/server.js"
  ]
  const remove = [
    vendor + "/bundle/ruby/3.4.0/cache/example.gem", vendor + "/ruby/share/ri/doc",
    pty + "/win32-arm64/pty.node", pty + "/darwin-x64/pty.node",
    pty + "/win32-x64/pty.pdb", modules + "/node-pty/build/Release/pty.pdb",
    modules + "/proxy/server.js.map", modules + "/proxy/server.d.ts.map"
  ]
  for (const path of [...keep, ...remove]) put(join(stage, path))

  execFileSync(process.execPath, [join(import.meta.dirname, "stage-windows.mjs")], { cwd: root })

  for (const path of [...keep, "public/assets/app-1.js"]) assert.ok(existsSync(join(stage, path)), path)
  for (const path of [...remove, "public/assets/app-2.js.map", "app/assets/builds/app.js"]) {
    assert.ok(!existsSync(join(stage, path)), path)
  }
  const readManifest = dir => JSON.parse(readFileSync(join(dir, "public/assets/.manifest.json"), "utf8"))
  assert.deepEqual(readManifest(root), manifest)
  assert.deepEqual(readManifest(stage), { "app.js": manifest["app.js"] })
})

test("fail packaging on missing runtime assets", t => {
  const root = fixture(t)
  put(join(root, "public/assets/.manifest.json"), '{"app.js":{"digested_path":"missing.js"}}')
  assert.throws(() => stageWindows(root), /Missing desktop asset: app.js/)
})

test("Windows builds refresh the latest proxy and save the exact version", () => {
  const script = readFileSync(new URL("./build-windows.ps1", import.meta.url), "utf8")
  const install = script.split(/\r?\n/).find(line => line.startsWith("npm install "))
  const args = install.split(/\s+/)
  for (const arg of ["--prefer-online", "--save-exact", "cli-openai-proxy@latest"]) {
    assert.ok(args.includes(arg), arg)
  }
})
