#!/usr/bin/env bash
# Proves the launchers work from a repo that holds the whole kit itself and has only .claude/bot-owner (no root copy):
# launch-cloud --from-checkout and launch-local. claude/gh/script are stubbed.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; export HOME="$T/home"; mkdir -p "$HOME"
pass=0 fail=0; ok() { if eval "$2"; then pass=$((pass+1)); echo "PASS $1"; else fail=$((fail+1)); echo "FAIL $1"; fi; }
# Copy the template (scripts, hooks, settings) into a temp git repo on main.
R="$T/repo"; mkdir -p "$R"; (cd "$ROOT" && tar cf - .claude scripts bootstrap) | (cd "$R" && tar xf -)
rm -f "$R/bot-owner"; printf 'gus\n' > "$R/.claude/bot-owner"
git -C "$R" init -q -b main; git -C "$R" config user.email t@t; git -C "$R" config user.name t
git -C "$R" remote add origin https://github.com/o/r.git; git -C "$R" add -A; git -C "$R" commit -qm init
B="$HOME/.config/factory-bots"; mkdir -p "$B"
printf 'BOT_OWNER=gus\nBOT_WEBHOOK_URL="https://hook.example/gus-SECRETURL"\nBOT_WEBHOOK_KEY=gus-SECRETKEY\n' > "$B/gus.env"; chmod 600 "$B/gus.env"
cat > "$T/script" <<'S'
#!/usr/bin/env bash
printf '%s\n' "$2" > "$CMD_OUT"; pwd > "$CMD_OUT.pwd"; echo "Session: https://claude.ai/code/session_TESTabc123" > "$3"
S
printf '#!/usr/bin/env bash\necho "$*" >> "$GH_CALLS"; exit 1\n' > "$T/gh"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" > "$CMD_OUT.local"\n' > "$T/claude"
chmod +x "$T/script" "$T/gh" "$T/claude"; export PATH="$T:$PATH" CMD_OUT="$T/cmd" GH_CALLS="$T/ghcalls"
echo "do it" > "$T/brief"
# Run the copies inside the temp repo too, not just the template's.
L="$R/bootstrap/launch-cloud.sh"
out=$(bash "$L" o/r claude/only-1 "$T/brief" --from-checkout "$R" --log "$T/log" 2>"$T/err"); rc=$?
ok "launch-cloud --from-checkout (clean main) accepted" '[ $rc = 0 ] && [ "$out" = https://claude.ai/code/session_TESTabc123 ] && [ ! -s "$T/ghcalls" ]'
ok "launch-cloud adds no model or effort flags" 'grep -q -- "claude --permission-mode" "$T/cmd"'
ok "launch-cloud left checkout on main, clean" '[ "$(git -C "$R" symbolic-ref --short HEAD)" = main ] && [ -z "$(git -C "$R" status --porcelain)" ] && [ "$(git -C "$R" branch --list | wc -l | tr -d " ")" = 1 ]'
out=$(bash "$ROOT/bootstrap/launch-cloud.sh" o/r claude/only-2 "$T/brief" --from-checkout "$R" --log "$T/log" 2>"$T/err"); rc=$?
ok "launch-cloud from the template itself accepted" '[ $rc = 0 ]'
git -C "$R" checkout -q -b claude/side
out=$(bash "$L" o/r claude/only-3 "$T/brief" --from-checkout "$R" --log "$T/log" 2>"$T/err"); rc=$?
ok "launch-cloud: checkout on non-main branch -> exit 5" '[ $rc = 5 ] && grep -q "not main" "$T/err"'
git -C "$R" checkout -q main
echo dirt >> "$R/.claude/bot-owner"
out=$(bash "$L" o/r claude/only-4 "$T/brief" --from-checkout "$R" --log "$T/log" 2>"$T/err"); rc=$?
ok "launch-cloud: dirty checkout -> exit 5" '[ $rc = 5 ] && grep -q "uncommitted" "$T/err"'
git -C "$R" checkout -q -- .claude/bot-owner
out=$(cd "$R" && bash bootstrap/launch-local.sh -- -p hi 2>"$T/err"); rc=$?
ok "launch-local adds no model or effort flags" '[ $rc = 0 ] && [ "$(head -1 "$T/cmd.local")" = --permission-mode ]'
ok "no secrets printed" '! grep -rq SECRET "$T/err" && ! grep -q SECRET <<<"$out"'
echo "pass=$pass fail=$fail"; [ $fail = 0 ]
