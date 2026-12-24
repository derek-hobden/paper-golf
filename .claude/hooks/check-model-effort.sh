#!/usr/bin/env bash
# Portable time limit: macOS has no `timeout`; try gtimeout, else run with no limit.
tlim() { t="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$t" "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$t" "$@"
  else "$@"; fi; }
# SessionStart guard (Flo, 1 Nov 2026). Derek wants every Claude Code session reliably on the fleet pin; the pin
# (model, effort, auto compact) lives only in fleet-defaults.json. CI jobs stay on Sonnet 5.5 and don't load this hook's settings model.
# Reads the SessionStart hook JSON on stdin (field `model`, optional per
# https://code.claude.com/docs/en/hooks#sessionstart-input) and the effective effort:
#   $CLAUDE_EFFORT, else $CLAUDE_CODE_EFFORT_LEVEL (set in .claude/settings.json `env`, outranks --effort/settings),
#   else modelSettings[model].effortLevel / effortLevel from .claude/settings.local.json then .claude/settings.json.
# On drift (model, effort or compact window not equal to fleet-defaults.json) it pings the owning bot through
# scripts/claude-hooks/bot-ping.sh with event `model_drift`, warns on stderr and in additionalContext.
# A model or effort of "default" there means Anthropic's default, so any value passes.
# Never blocks or crashes the session: always exit 0. Expected values can be overridden for tests only.
root="${CLAUDE_PROJECT_DIR:-$PWD}"
# Expected values come from .claude/fleet-defaults.json, else repo-root fleet-defaults.json, via the shared resolver
# scripts/fleet/fleet-defaults.sh when the repo has it (same order inlined otherwise);
# EXPECT_* env overrides are for tests. Built-in fallback only if the file is missing or unreadable.
fd="$( [ -f "$root/scripts/fleet/fleet-defaults.sh" ] && bash "$root/scripts/fleet/fleet-defaults.sh" --root "$root" path 2>/dev/null)" || fd=""
[ -n "$fd" ] || { fd="$root/.claude/fleet-defaults.json"; [ -f "$fd" ] || fd="$root/fleet-defaults.json"; }
fdv="$(FD="$fd" python3 -c 'import json,os;d=json.load(open(os.environ["FD"]));print(d["model"],d["effort"],int(d["autoCompactWindow"]))' 2>/dev/null)" || fdv=""
[ -n "$fdv" ] || { fdv="default default 400000"; echo "check-model-effort: $fd missing or unreadable, using built-in defaults" >&2; }
set -- $fdv
want_model="${EXPECT_MODEL:-$1}"; want_effort="${EXPECT_EFFORT:-$2}"; want_compact="${EXPECT_COMPACT:-$3}"
input=""; [ -t 0 ] || IFS= read -r -d '' -t 2 input || true  # no `timeout` needed (macOS)
result="$(HOOK_INPUT="$input" ROOT="$root" WANT_MODEL="$want_model" WANT_EFFORT="$want_effort" WANT_COMPACT="$want_compact" tlim 3 python3 - <<'PY' 2>/dev/null
import json,os,re
try: h=json.loads(os.environ.get("HOOK_INPUT") or "{}")
except Exception: h={}
want_m=os.environ["WANT_MODEL"]; want_e=os.environ["WANT_EFFORT"]
model=h.get("model") or os.environ.get("ANTHROPIC_MODEL") or ""
def settings():
    for f in ("settings.local.json","settings.json"):
        try: yield json.load(open(os.path.join(os.environ["ROOT"],".claude",f)))
        except Exception: pass
cfg=list(settings())
if not model:
    model=next((c.get("model") for c in cfg if c.get("model")),"")
effort=os.environ.get("CLAUDE_EFFORT") or os.environ.get("CLAUDE_CODE_EFFORT_LEVEL") or ""
src="env" if effort else ""
if not effort:
    base=re.sub(r"(\[1m\]|-\d{8})$","",model)
    for c in cfg:
        e=((c.get("modelSettings") or {}).get(base) or {}).get("effortLevel") or c.get("effortLevel")
        if e: effort,src=e,"settings"; break
base=re.sub(r"(\[1m\]|-\d{8})$","",model)
problems=[]
if want_m!="default" and base!=want_m: problems.append(f"model is {model or 'unknown'} (want {want_m})")
if want_e!="default" and effort!=want_e: problems.append(f"effort is {effort or 'unknown'} (want {want_e})")
compact=os.environ.get("CLAUDE_CODE_AUTO_COMPACT_WINDOW") or next((str(c["autoCompactWindow"]) for c in cfg if c.get("autoCompactWindow") is not None),"")
if compact!=os.environ["WANT_COMPACT"]: problems.append(f"auto compact window is {compact or 'unset'} (want {os.environ['WANT_COMPACT']})")
print(json.dumps({"ok":not problems,"model":model,"effort_level":effort,"effort_source":src,"auto_compact_window":compact,
  "message":"MODEL DRIFT: "+"; ".join(problems)+". Derek requires %s at %s effort with auto compact at %s tokens for every Claude Code session (fleet-defaults.json)."%(want_m,want_e,os.environ["WANT_COMPACT"]) if problems else ""}))
PY
)"
[ -n "$result" ] || exit 0
ok="$(printf '%s' "$result" | python3 -c 'import json,sys;print(json.load(sys.stdin)["ok"])' 2>/dev/null)"
[ "$ok" = "False" ] || exit 0
msg="$(printf '%s' "$result" | python3 -c 'import json,sys;print(json.load(sys.stdin)["message"])' 2>/dev/null)"
echo "!!!!!!!!!! $msg !!!!!!!!!!" >&2
ping="$root/scripts/claude-hooks/bot-ping.sh"
[ -f "$ping" ] && printf '%s' "$result" | tlim 8 bash "$ping" model_drift >/dev/null 2>&1 || true
MSG="$msg" WM="$want_model" WE="$want_effort" python3 -c 'import json,os;print(json.dumps({"systemMessage":os.environ["MSG"],"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":os.environ["MSG"]+" Tell the user and stop: relaunch with "+(" ".join(f+" "+v for f,v in (("--model",os.environ["WM"]),("--effort",os.environ["WE"])) if v!="default") or "no model or effort flag")+"."}}))' 2>/dev/null || true
exit 0
