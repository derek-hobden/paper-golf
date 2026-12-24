#!/usr/bin/env bash
# What one run of "Approval signal" asks for: the owner's approval, dropping an
# old one, or nothing.
#
# GitHub blocks pull_request_target in public repositories since 2 Dec 2026, so
# owner-approval.yml no longer hears the label itself. approval-signal.yml does,
# on `pull_request`, with no secret and no permission, and says nothing: its run
# finishing starts owner-approval.yml on workflow_run, which runs main's copy.
# The signal's workflow file is the pull request's own, so nothing it could say
# would be proof. This reads GitHub's record instead: the run (its head commit,
# who caused it and when), the label's event and the pull request.
#
#   GH_TOKEN=<read-only token> RUN_ID=<id> RUN_ACTOR=<login> \
#     RUN_CREATED_AT=<iso> HEAD_SHA=<sha> HEAD_BRANCH=<branch> \
#     bash scripts/ship/approval-event.sh
#
# All five come from github.event.workflow_run, which GitHub writes.
#
# act=approve  the `approved` label is on, and this is the run its last label
#              event started: the first run of the signal for this branch since
#              then, caused by the person who added it, within 10 minutes. The
#              head is that run's, so a push after the label is another head and
#              owner-approve.sh refuses it.
# act=dismiss  any later run, which is a push: the approval covered an older
#              head.
# act=none     no open pull request to main for the branch, or a run from before
#              the label went on.
#
# Prints act, pr, actor, head and reason, and writes the first four to
# $GITHUB_OUTPUT. Whether the actor may approve is owner-approve.sh's to say.
# It only reads. Exit 0 on every decision, 1 when something cannot be read, 2 on
# a usage error.
set -euo pipefail
case "${1:-}" in -h | --help) sed -n '2,33p' "$0"; exit 0 ;; esac
[ $# -eq 0 ] || { echo "usage: approval-event.sh (see --help)" >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/ship/lib.sh
. "$here/lib.sh"
ship_need gh jq

SIGNAL_WORKFLOW=approval-signal.yml
MAX_LAG=600 # seconds from the label event to the run it started

ISO='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'
[[ "${RUN_ID:-}" =~ ^[0-9]+$ ]] || { echo "RUN_ID must be a run id" >&2; exit 2; }
[[ "${RUN_CREATED_AT:-}" =~ $ISO ]] || { echo "RUN_CREATED_AT must be a UTC time" >&2; exit 2; }
[[ "${HEAD_SHA:-}" =~ ^[0-9A-Za-z]+$ ]] || { echo "HEAD_SHA is not a commit sha" >&2; exit 2; }
[ -n "${RUN_ACTOR:-}" ] || { echo "RUN_ACTOR is not set" >&2; exit 2; }
[ -n "${HEAD_BRANCH:-}" ] || { echo "HEAD_BRANCH is not set" >&2; exit 2; }

pr=''
actor=''
decided() {
  printf 'act=%s\npr=%s\nactor=%s\nhead=%s\n' "$1" "$pr" "$actor" "$HEAD_SHA" | tee -a "${GITHUB_OUTPUT:-/dev/null}"
  echo "reason=$2"
  exit 0
}
cannot() {
  echo "cannot read $1" >&2
  exit 1
}
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

branch="$(jq -rn --arg b "$HEAD_BRANCH" '$b | @uri')"
pr="$(gh api "/repos/$SHIP_REPO/pulls?state=open&base=main&head=${SHIP_REPO%%/*}:$branch&per_page=1" \
  --jq '.[0].number // empty')" || cannot "the open pull requests of $HEAD_BRANCH"
[ -n "$pr" ] || decided none "no open pull request to main for $HEAD_BRANCH"
[[ "$pr" =~ ^[0-9]+$ ]] || cannot "the pull request number of $HEAD_BRANCH"

labels="$(gh api "/repos/$SHIP_REPO/issues/$pr/labels?per_page=100" --jq '.[].name')" ||
  cannot "the labels of pull request $pr"
grep -qxF -- "$SHIP_APPROVED_LABEL" <<<"$labels" ||
  decided dismiss "the $SHIP_APPROVED_LABEL label is not on pull request $pr, so no approval by it stands"

# The last time the label went on, and who put it there.
events="$(gh api --paginate "/repos/$SHIP_REPO/issues/$pr/events?per_page=100" --jq '
  .[] | select(.event == "labeled" and .label.name == "'"$SHIP_APPROVED_LABEL"'")
  | "\(.created_at) \(.actor.login)"')" || cannot "the events of pull request $pr"
last="$(LC_ALL=C sort <<<"$events" | tail -n 1)"
labeled_at="${last%% *}"
actor="${last#* }"
if ! [[ "$labeled_at" =~ $ISO ]] || [ -z "$actor" ]; then
  echo "pull request $pr has the $SHIP_APPROVED_LABEL label and no event that says who added it" >&2
  exit 1
fi
# Times in one fixed UTC format sort as text.
[[ ! "$RUN_CREATED_AT" < "$labeled_at" ]] ||
  decided none "this run started before the $SHIP_APPROVED_LABEL label went on, so it is not about it"

# A label this workflow does not act on leaves a skipped run, which is not one.
runs="$(gh api "/repos/$SHIP_REPO/actions/workflows/$SIGNAL_WORKFLOW/runs?event=pull_request&branch=$branch&created=%3E%3D$labeled_at&per_page=100" --jq '
  .workflow_runs[]
  | select(.head_repository.full_name == "'"$SHIP_REPO"'")
  | select(.conclusion != "skipped")
  | "\(.created_at) \(.id)"')" || cannot "the $SIGNAL_WORKFLOW runs of $HEAD_BRANCH"
first="$(printf '%s\n%s %s\n' "$runs" "$RUN_CREATED_AT" "$RUN_ID" | grep -v '^$' |
  LC_ALL=C sort -k1,1 -k2,2n | head -n 1)"
lag="$(jq -rn --arg a "$labeled_at" --arg b "$RUN_CREATED_AT" '($b | fromdate) - ($a | fromdate)')"

if [ "${first#* }" = "$RUN_ID" ] && [ "$(lower "$RUN_ACTOR")" = "$(lower "$actor")" ] && [ "$lag" -le "$MAX_LAG" ]; then
  decided approve "$actor added the $SHIP_APPROVED_LABEL label to pull request $pr at $HEAD_SHA"
fi
decided dismiss "pull request $pr changed after $actor added the $SHIP_APPROVED_LABEL label, so that approval does not cover $HEAD_SHA"
