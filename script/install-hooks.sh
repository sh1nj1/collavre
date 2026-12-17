#!/bin/bash
set -euo pipefail

# Resolve the shared hooks directory even when .git is a worktree pointer.
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source_hook=".githooks/pre-push"
if git config --get core.hooksPath >/dev/null; then
    active_hook="$(git rev-parse --git-path hooks)/pre-push"
    if [[ "$source_hook" -ef "$active_hook" && -x "$active_hook" ]]; then
        echo "Pre-push hook already active."
        exit 0
    fi
    echo "Custom core.hooksPath configured. Install .githooks/pre-push there manually." >&2
    exit 1
fi

hooks_dir="$(git rev-parse --git-common-dir)/hooks"
mkdir -p "$hooks_dir"
install -m 755 "$source_hook" "$hooks_dir/pre-push"
echo "Installed pre-push hook."
