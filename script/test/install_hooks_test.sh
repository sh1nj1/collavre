#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
repo="$(mktemp -d)"
trap 'rm -rf "$repo"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q "$repo"
cd "$repo"
mkdir .githooks script
cp "$root/.githooks/pre-push" .githooks/
cp "$root/script/install-hooks.sh" script/
git add .
git -c user.email=test@example.org -c user.name=Test commit -qm initial
git worktree add -q --detach linked
linked/script/install-hooks.sh
test -x .git/hooks/pre-push
cmp .githooks/pre-push .git/hooks/pre-push

git config core.hooksPath .githooks
./script/install-hooks.sh
git config core.hooksPath custom
if ./script/install-hooks.sh; then exit 1; fi
test ! -e custom/pre-push
