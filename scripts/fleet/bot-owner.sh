#!/usr/bin/env bash
# Finds which bot a repo belongs to (bash 3.2 safe). Canonical: .claude/bot-owner; fallback: repo-root bot-owner.
# Usage: bot-owner.sh [--root DIR] owner|owner-path
#   owner: trimmed + lowercased; exit 5 if missing or not ^[a-z0-9-]+$ after that.
set -eu
root="${CLAUDE_PROJECT_DIR:-$PWD}"
while [ $# -gt 1 ]; do case "$1" in --root) root="$2"; shift 2;; *) break;; esac; done
key="${1:?owner|owner-path}"
case "$key" in owner|owner-path) ;; *) echo "unknown key $key" >&2; exit 2;; esac
of=""; for f in "$root/.claude/bot-owner" "$root/bot-owner"; do [ -f "$f" ] && { of="$f"; break; }; done
[ -n "$of" ] || { echo "no .claude/bot-owner (or bot-owner) under $root" >&2; exit 5; }
[ "$key" = owner-path ] && { echo "$of"; exit 0; }
o="$(tr -d ' \t\r\n' < "$of" | tr 'A-Z' 'a-z')"; raw="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$of" | sed '/^$/d')"
[ "$(printf '%s' "$raw" | tr 'A-Z' 'a-z')" = "$o" ] || { echo "$of must hold one lowercase token (gus|bob|rob|mel|flo|cat|dan)" >&2; exit 5; }
case "$o" in ''|*[!a-z0-9-]*) echo "$of must hold one token matching ^[a-z0-9-]+\$" >&2; exit 5;; esac
echo "$o"
