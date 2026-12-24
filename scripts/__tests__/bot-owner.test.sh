#!/usr/bin/env bash
# Tests the shared bot-owner lookup (scripts/fleet/bot-owner.sh): .claude/ first, repo-root fallback, normalization,
# and that launch-local.sh and install-claude-dir.sh follow it.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; FD="$ROOT/scripts/fleet/bot-owner.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0 fail=0; ok() { if eval "$2"; then pass=$((pass+1)); echo "PASS $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
R="$T/r"; mkdir -p "$R/.claude"
own() { printf "$1" > "$R/.claude/bot-owner"; out=$(bash "$FD" --root "$R" owner 2>"$T/err"); rc=$?; }
own ' Gus\n'; ok "owner ' Gus\\\\n' -> gus" '[ $rc = 0 ] && [ "$out" = gus ]'
own 'DAN'; ok "owner DAN -> dan" '[ "$out" = dan ]'
own '\n\n  mel  \n\n'; ok "owner blank lines/spaces trimmed" '[ "$out" = mel ]'
own 'my-bot2\n'; ok "owner with digit/hyphen ok" '[ "$out" = my-bot2 ]'
own 'two words\n'; ok "owner 'two words' refused exit 5" '[ $rc = 5 ] && [ -z "$out" ]'
own 'gus\nbob\n'; ok "owner on two lines refused" '[ $rc = 5 ]'
own 'gus!'; ok "owner with ! refused" '[ $rc = 5 ]'
own 'gus_x'; ok "owner with underscore refused" '[ $rc = 5 ]'
own ''; ok "empty owner refused" '[ $rc = 5 ]'
own 'gus'; echo bob > "$R/bot-owner"; out=$(bash "$FD" --root "$R" owner); ok "bot-owner: .claude/ wins over root" '[ "$out" = gus ]'
rm "$R/.claude/bot-owner"; out=$(bash "$FD" --root "$R" owner); ok "bot-owner: root fallback" '[ "$out" = bob ]'
rm "$R/bot-owner"; bash "$FD" --root "$R" owner 2>/dev/null; rc=$?; ok "no bot-owner: exit 5" '[ $rc = 5 ]'
# launch-local: root fallback
H="$T/home"; mkdir -p "$H/.config/factory-bots" "$T/bin"
printf 'BOT_OWNER=cat\nBOT_WEBHOOK_URL=https://h.example/x\nBOT_WEBHOOK_KEY=k\n' > "$H/.config/factory-bots/cat.env"; chmod 600 "$H/.config/factory-bots/cat.env"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" > "$ARGS_OUT"; echo "$BOT_OWNER" >> "$ARGS_OUT"\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
L2="$T/l"; mkdir -p "$L2"; printf ' CAT \n' > "$L2/bot-owner"
out=$(HOME="$H" PATH="$T/bin:$PATH" ARGS_OUT="$T/args" bash "$ROOT/bootstrap/launch-local.sh" --repo "$L2" 2>"$T/err"); rc=$?
ok "launch-local: root bot-owner fallback, owner normalized" '[ $rc = 0 ] && grep -qx cat "$T/args"'
printf 'two words' > "$L2/bot-owner"; rm -f "$T/args"
out=$(HOME="$H" PATH="$T/bin:$PATH" ARGS_OUT="$T/args" bash "$ROOT/bootstrap/launch-local.sh" --repo "$L2" 2>"$T/err"); rc=$?
ok "launch-local: 'two words' owner refused exit 5" '[ $rc = 5 ] && [ ! -f "$T/args" ] && grep -q "one lowercase token" "$T/err"'
# install-claude-dir: same lookup + validation (only in a repo that carries that script)
if [ -f "$ROOT/bootstrap/install-claude-dir.sh" ]; then
ST="$T/stage"; mkdir -p "$ST/dot-claude"
echo '{}' > "$ST/dot-claude/settings.json"
printf 'two words\n' > "$ST/dot-claude/bot-owner"; D="$T/dest"; mkdir -p "$D"
sh "$ROOT/bootstrap/install-claude-dir.sh" "$D" "$ST" >/dev/null 2>"$T/err"; rc=$?
ok "install: bad staged bot-owner refused exit 5, nothing installed" '[ $rc = 5 ] && [ ! -d "$D/.claude" ]'
printf ' Flo\n' > "$ST/dot-claude/bot-owner"; sh "$ROOT/bootstrap/install-claude-dir.sh" "$D" "$ST" >/dev/null 2>"$T/err"; rc=$?
ok "install: ok owner, no warnings" '[ $rc = 0 ] && [ -f "$D/.claude/bot-owner" ] && ! grep -q warning "$T/err"'
rm "$ST/dot-claude/bot-owner"; D2="$T/d2"; mkdir -p "$D2"; printf 'rob\n' > "$D2/bot-owner"
sh "$ROOT/bootstrap/install-claude-dir.sh" "$D2" "$ST" >/dev/null 2>"$T/err"; rc=$?
ok "install: repo-root fallback accepted (no warnings)" '[ $rc = 0 ] && ! grep -q warning "$T/err"'
fi
echo "pass=$pass fail=$fail"; [ $fail = 0 ]
