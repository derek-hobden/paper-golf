#!/usr/bin/env bash
# The merge gate, and it spends nothing. Until 29 Nov 2026 it waited for a paid
# Claude review to pass since the last ready mark; Derek turned the review off
# to cut API spend, so it now answers one question:
#
#   is the pull request ready (not a draft)?
#
# GitHub's own branch protection still requires Derek's Approve review and the
# other required checks (check, smoke, pr-video), so this is not the only gate.
#
#   GH_TOKEN=... PR=<number> bash scripts/ship/ready-gate.sh check
#   GH_TOKEN=... PR=<number> bash scripts/ship/ready-gate.sh report
#
# check  prints the verdict and exits 1 when the gate is not satisfied: that is
#        the required status check, run on every pull request event.
# report does the same, then records the verdict as a `ready-gate` check run
#        on the pull request's head commit, and exits 0 whatever the verdict
#        (the by-hand dispatch on main).
#
# A draft is red on purpose ("mark it ready when it is finished"). A fork and
# the dependency bots are green. Reads through gh; the only write is that check
# run. Exit 0 satisfied, 1 not satisfied (check only), 2 on a usage error.
set -euo pipefail
case "${1:-}" in -h | --help) sed -n '2,23p' "$0"; exit 0 ;; esac
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/ship/lib.sh
. "$here/lib.sh"

mode="${1:-}"
case "$mode" in check | report) ;; *) echo "usage: ready-gate.sh check|report (see --help)" >&2; exit 2 ;; esac
[ $# -eq 1 ] || { echo "usage: ready-gate.sh check|report (see --help)" >&2; exit 2; }
ship_need gh jq
[ -n "${PR:-}" ] || { echo "PR is not set" >&2; exit 2; }
case "$PR" in '' | *[!0-9]*) echo "PR must be a pull request number" >&2; exit 2 ;; esac

# The check this gate records.
GATE_CHECK=ready-gate

verdict=''   # success | failure
summary=''

# The pull request, as four tab-separated fields.
read_pr() {
  local pr_row
  pr_row="$(gh api "/repos/$SHIP_REPO/pulls/$PR" \
    --jq '[(.draft|tostring), .head.sha, (.head.repo.full_name // ""), .user.login] | @tsv')" || return 1
  IFS=$'\t' read -r pr_draft pr_head pr_head_repo pr_author <<<"$pr_row"
}
read_pr || {
  echo "cannot read pull request $PR" >&2
  exit 2
}

decide() {
  if [ -n "$pr_head_repo" ] && [ "$pr_head_repo" != "$SHIP_REPO" ]; then
    verdict=success
    summary="The head is the fork $pr_head_repo. Nothing to wait for."
    return 0
  fi
  case "$pr_author" in
    'dependabot[bot]' | 'renovate[bot]')
      verdict=success
      summary="$pr_author pull request. Nothing to wait for."
      return 0
      ;;
  esac
  if [ "$pr_draft" = true ]; then
    verdict=failure
    summary="This pull request is a draft. Work on it as long as you like — the free checks run on every push. Mark it ready for review when it is finished."
    return 0
  fi
  verdict=success
  summary="Ready for review. The Claude review is off (29 Nov 2026), so there is nothing to wait for; Derek's Approve review and the other required checks still gate the merge."
}

decide

printf 'ready-gate: %s\n%s\n' "$verdict" "$summary"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  printf '### Ready gate\n\n%s\n' "$summary" >>"$GITHUB_STEP_SUMMARY"
fi

if [ "$mode" = check ]; then
  if [ "$verdict" != success ]; then
    bash "$here/check-summary.sh" ready-gate "$summary"
    exit 1
  fi
  exit 0
fi

# report: the verdict belongs on the pull request's head commit, because this
# run is a dispatch on main and its own job status lands there instead.
body="$(mktemp)"
trap 'rm -f "$body"' EXIT
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
url="${GITHUB_SERVER_URL:-https://github.com}/$SHIP_REPO/actions/runs/${GITHUB_RUN_ID:-0}"
jq -n --arg name "$GATE_CHECK" --arg sha "$pr_head" --arg conclusion "$verdict" \
  --arg now "$now" --arg url "$url" --arg summary "$summary" \
  '{name:$name, head_sha:$sha, status:"completed", conclusion:$conclusion,
    started_at:$now, completed_at:$now, details_url:$url,
    output:{title:"Ready gate", summary:$summary}}' >"$body"
if gh api --method POST "/repos/$SHIP_REPO/check-runs" --input "$body" >/dev/null; then
  echo "ready-gate: recorded $verdict on $pr_head"
else
  echo "ready-gate: could not record the check run on $pr_head" >&2
fi
exit 0
