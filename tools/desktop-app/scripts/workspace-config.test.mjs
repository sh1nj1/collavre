import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

for (const prefix of ["", "engines/collavre/"]) {
  const cli = fileURLToPath(new URL(`../../../${prefix}skills/collavre/scripts/collavre`, import.meta.url));

  test(`${prefix}collavre keeps auth and Git configuration scoped`, t => {
    const home = mkdtempSync(path.join(tmpdir(), "collavre-local-"));
    t.after(() => rmSync(home, { recursive: true, force: true }));
    const env = { ...process.env, HOME: home, GIT_CONFIG_NOSYSTEM: "1" };
    delete env.COLLAVRE_CONFIG_DIR;
    const run = (command, ...args) => spawnSync(command, args, { cwd: home, env, encoding: "utf8" });
    const auth = token => {
      const result = run(process.execPath, cli, "auth", "--url", "http://127.0.0.1:1", "--token", token);
      assert.equal(result.status, 0, result.stderr);
    };
    const token = dir => JSON.parse(readFileSync(path.join(dir, "config.json"), "utf8")).token;
    auth("global");
    for (const id of ["agent-a", "agent-b"]) {
      env.COLLAVRE_CONFIG_DIR = path.join(home, id);
      const missing = run(process.execPath, cli, "list");
      assert.equal(missing.status, 1);
      assert.match(missing.stderr, /Not configured/);
      auth(id);
    }
    assert.equal(token(path.join(home, ".config", "collavre")), "global");
    assert.equal(token(path.join(home, "agent-a")), "agent-a");
    assert.equal(token(path.join(home, "agent-b")), "agent-b");
    assert.equal(run("git", "init").status, 0);
    assert.equal(run(process.execPath, cli, "git-setup").status, 0);
    const key = "credential.https://github.com.helper";
    assert.match(run("git", "config", "--local", "--get-all", key).stdout, /COLLAVRE_CONFIG_DIR/);
    assert.equal(run("git", "config", "--global", "--get-all", key).stdout, "");
    for (const invalid of ["", "relative"]) {
      env.COLLAVRE_CONFIG_DIR = invalid;
      assert.match(run(process.execPath, cli, "list").stderr, /absolute directory/);
    }
  });
}
