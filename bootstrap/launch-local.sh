#!/usr/bin/env bash
# Local Claude Code launcher (Mac or Linux, bash 3.2 ok). Clean env, the repo owner's bot settings only,
# and whatever model settings the developer already uses. Refuses with exit 5 on any mismatch (see bot-launch-lib.sh).
# Usage: launch-local.sh [--repo DIR] [--] [extra claude args...]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; . "$here/bot-launch-lib.sh"
repo="$PWD"
while [ $# -gt 0 ]; do case "$1" in
  --repo) repo="$2"; shift;;
  --) shift; break;; *) break;; esac; shift; done
repo="$(cd "$repo" && pwd)"
bl_clean_env
bl_load_bot "$repo"
cd "$repo"
set -- --permission-mode bypassPermissions "$@"
exec env -u ANTHROPIC_API_KEY claude "$@"
