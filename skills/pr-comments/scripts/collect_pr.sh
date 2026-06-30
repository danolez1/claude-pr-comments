#!/usr/bin/env bash
#
# collect_pr.sh — exhaustively collect every comment surface, review thread,
# review summary, and CI signal for a GitHub pull request, fully paginated.
#
# Usage:
#   collect_pr.sh                 # PR for the current git branch
#   collect_pr.sh 6881            # PR number in the current repo
#   collect_pr.sh https://github.com/owner/repo/pull/6881
#
# Output:
#   - Writes all raw data as JSON files into a fresh temp workspace dir.
#   - Prints a human-readable SUMMARY (counts + completeness check) to stdout,
#     followed by a line "WORKSPACE: <dir>" so the caller knows where to read.
#
# Design goal: nothing is left uncollected, and a partial pull never reads as a
# complete one. Every list endpoint is paginated. Collected counts are
# cross-checked against the authoritative totals GitHub reports (thread total
# via GraphQL; issue/review-comment totals from the PR payload). A fetch that
# FAILS is recorded as a failed surface — distinct from a surface that is
# genuinely empty — so a network blip can never masquerade as "0 comments, OK".

set -euo pipefail

err() { printf 'collect_pr: %s\n' "$*" >&2; }
die() { err "$*"; exit 1; }

command -v gh >/dev/null 2>&1 || die "gh CLI not found"
command -v jq >/dev/null 2>&1 || die "jq not found"
gh auth status >/dev/null 2>&1 || die "gh is not authenticated (run: gh auth login)"

ARG="${1:-}"

# --- Resolve owner / repo / PR number -------------------------------------
OWNER="" ; REPO="" ; NUM=""
current_repo() {
  local nwo
  nwo=$(gh repo view --json nameWithOwner -q .nameWithOwner) \
    || die "not inside a GitHub repo and no PR URL given"
  OWNER="${nwo%%/*}"
  REPO="${nwo#*/}"
}

if [[ "$ARG" =~ github\.com/([^/]+)/([^/]+)/pull/([0-9]+) ]]; then
  OWNER="${BASH_REMATCH[1]}" ; REPO="${BASH_REMATCH[2]}" ; NUM="${BASH_REMATCH[3]}"
elif [[ "$ARG" =~ ^[0-9]+$ ]]; then
  NUM="$ARG" ; current_repo
elif [[ -z "$ARG" ]]; then
  current_repo
  NUM=$(gh pr view --json number -q .number 2>/dev/null) \
    || die "no PR found for the current branch; pass a PR number or URL"
else
  die "unrecognized PR argument: '$ARG' (expected a number, a pull URL, or nothing)"
fi

[[ -n "$NUM" ]] || die "could not determine PR number"

# --- Workspace ------------------------------------------------------------
WS="$(mktemp -d)/pr-${OWNER}-${REPO}-${NUM}"
ERR_DIR="$WS/.errors"
mkdir -p "$WS/logs" "$ERR_DIR"

# fetch_array <surface-name> <out-file> <jq-selector> <gh args...>
# Runs `gh <args> --paginate -q <selector> | jq -s '.'`, slurping every page's
# elements into one JSON array. On pipeline failure (network, 5xx, auth) it
# writes an empty array AND drops a marker in ERR_DIR so the completeness check
# can tell "failed to fetch" apart from "genuinely empty". Always returns 0 so
# it is safe to background under `set -e`.
fetch_array() {
  local name="$1" out="$2" sel="$3" ; shift 3
  if gh "$@" --paginate -q "$sel" 2>/dev/null | jq -s '.' > "$out"; then
    return 0
  fi
  echo '[]' > "$out"
  : > "$ERR_DIR/$name"
}

# --- PR metadata (sequential: we need the head SHA + authoritative counts) --
gh api "repos/$OWNER/$REPO/pulls/$NUM" > "$WS/pr.json" \
  || die "failed to fetch PR #$NUM in $OWNER/$REPO"
SHA=$(jq -r '.head.sha' "$WS/pr.json")
BRANCH=$(jq -r '.head.ref' "$WS/pr.json")
STATE=$(jq -r '.state' "$WS/pr.json")
TITLE=$(jq -r '.title' "$WS/pr.json")
URL=$(jq -r '.html_url' "$WS/pr.json")
# GitHub reports these totals on the PR payload — the authoritative cross-check.
EXP_ISSUE=$(jq -r '.comments // empty' "$WS/pr.json")
EXP_RCOMMENTS=$(jq -r '.review_comments // empty' "$WS/pr.json")

FAIL_FILTER='select(.conclusion=="failure" or .conclusion=="timed_out" or .conclusion=="cancelled")'

# Review THREADS via GraphQL — the only source of isResolved / isOutdated.
# gh injects $endCursor for --paginate when the query exposes pageInfo.
read -r -d '' THREAD_QUERY <<'GQL' || true
query($owner:String!,$repo:String!,$num:Int!,$endCursor:String){
  repository(owner:$owner,name:$repo){
    pullRequest(number:$num){
      reviewThreads(first:100, after:$endCursor){
        pageInfo{ hasNextPage endCursor }
        nodes{
          isResolved isOutdated isCollapsed
          path line startLine diffSide
          comments(first:100){
            totalCount
            nodes{
              author{ login } body createdAt url path line originalLine diffHunk
            }
          }
        }
      }
    }
  }
}
GQL

# --- Collect every surface in parallel (no cross-dependencies) -------------
# 1) Conversation-tab comments
fetch_array issue_comments  "$WS/issue_comments.json"  '.[]' \
  api "repos/$OWNER/$REPO/issues/$NUM/comments" &
# 2) Review summaries (APPROVED / CHANGES_REQUESTED / COMMENTED + body)
fetch_array reviews         "$WS/reviews.json"         '.[]' \
  api "repos/$OWNER/$REPO/pulls/$NUM/reviews" &
# 3) Inline diff comments (REST: has diff_hunk; no resolved status)
fetch_array review_comments "$WS/review_comments.json" '.[]' \
  api "repos/$OWNER/$REPO/pulls/$NUM/comments" &
# 4) Review threads with resolution status (GraphQL)
fetch_array review_threads  "$WS/review_threads.json"  '.data.repository.pullRequest.reviewThreads.nodes[]' \
  api graphql -f query="$THREAD_QUERY" -F owner="$OWNER" -F repo="$REPO" -F num="$NUM" &
# 5) CI check-runs
fetch_array checks          "$WS/checks.json"          '.check_runs[]' \
  api "repos/$OWNER/$REPO/commits/$SHA/check-runs" &
# 6) Legacy commit statuses (external CI not surfaced as check-runs)
fetch_array statuses        "$WS/statuses.json"        '.statuses[]' \
  api "repos/$OWNER/$REPO/commits/$SHA/status" &
# 7) Workflow runs for this head SHA (for failed-step logs)
fetch_array runs            "$WS/runs.json"            '.workflow_runs[]' \
  api "repos/$OWNER/$REPO/actions/runs?head_sha=$SHA&per_page=100" &

# Authoritative thread count, for the completeness cross-check. A "?" here means
# the guarantee could NOT be verified — treated as INCOMPLETE below, never OK.
(
  gh api graphql \
    -f query='query($owner:String!,$repo:String!,$num:Int!){repository(owner:$owner,name:$repo){pullRequest(number:$num){reviewThreads{totalCount}}}}' \
    -F owner="$OWNER" -F repo="$REPO" -F num="$NUM" \
    -q '.data.repository.pullRequest.reviewThreads.totalCount' > "$WS/thread_total.txt" 2>/dev/null \
    || echo '?' > "$WS/thread_total.txt"
) &

wait
THREAD_TOTAL=$(cat "$WS/thread_total.txt")

# --- Failed-run logs (parallel; each writes a distinct file) ---------------
FAILED_IDS=$(jq -r ".[] | $FAIL_FILTER | .id" "$WS/runs.json" | sort -u)
for id in $FAILED_IDS; do
  ( gh run view "$id" --repo "$OWNER/$REPO" --log-failed > "$WS/logs/run-$id.log" 2>/dev/null || true ) &
done
wait

# --- Counts ---------------------------------------------------------------
N_ISSUE=$(jq 'length' "$WS/issue_comments.json")
N_REVIEWS=$(jq 'length' "$WS/reviews.json")
N_RCOMMENTS=$(jq 'length' "$WS/review_comments.json")
N_THREADS=$(jq 'length' "$WS/review_threads.json")
N_UNRESOLVED=$(jq '[.[] | select(.isResolved==false)] | length' "$WS/review_threads.json")
TRUNCATED_THREADS=$(jq '[.[] | select(.comments.totalCount > (.comments.nodes|length))] | length' "$WS/review_threads.json")
N_CHECKS=$(jq 'length' "$WS/checks.json")
N_CHECK_FAIL=$(jq "[.[] | $FAIL_FILTER] | length" "$WS/checks.json")
N_FAILRUNS=$(jq "[.[] | $FAIL_FILTER] | length" "$WS/runs.json")

# --- Completeness check (covers all surfaces, not just threads) -----------
PROBLEMS=""
add_problem() { PROBLEMS="${PROBLEMS:+$PROBLEMS; }$1"; }

FETCH_ERRORS=$(ls "$ERR_DIR" 2>/dev/null | paste -sd, -)
[[ -n "$FETCH_ERRORS" ]] && add_problem "fetch FAILED on: $FETCH_ERRORS (those surfaces may be partial)"

if [[ "$THREAD_TOTAL" =~ ^[0-9]+$ ]]; then
  [[ "$THREAD_TOTAL" != "$N_THREADS" ]] && add_problem "threads: collected $N_THREADS of $THREAD_TOTAL"
else
  add_problem "threads: total could not be verified (count query failed)"
fi
[[ -n "$EXP_ISSUE"     && "$EXP_ISSUE"     != "$N_ISSUE"     ]] && add_problem "issue_comments: collected $N_ISSUE of $EXP_ISSUE"
[[ -n "$EXP_RCOMMENTS" && "$EXP_RCOMMENTS" != "$N_RCOMMENTS" ]] && add_problem "review_comments: collected $N_RCOMMENTS of $EXP_RCOMMENTS"
(( TRUNCATED_THREADS > 0 )) && add_problem "$TRUNCATED_THREADS thread(s) have >100 replies — inner comments truncated"

COMPLETE="OK"
[[ -n "$PROBLEMS" ]] && COMPLETE="INCOMPLETE: $PROBLEMS"

# --- Summary --------------------------------------------------------------
{
  echo "PR #$NUM  [$STATE]  $TITLE"
  echo "$URL"
  echo "repo=$OWNER/$REPO  branch=$BRANCH  head=$SHA"
  echo "----------------------------------------------------------------"
  echo "issue_comments (conversation) : $N_ISSUE${EXP_ISSUE:+ / $EXP_ISSUE expected}"
  echo "reviews (summaries)           : $N_REVIEWS"
  echo "review_comments (inline,REST) : $N_RCOMMENTS${EXP_RCOMMENTS:+ / $EXP_RCOMMENTS expected}"
  echo "review_threads (GraphQL)      : $N_THREADS  (total reported: $THREAD_TOTAL)"
  echo "  unresolved threads          : $N_UNRESOLVED"
  echo "check-runs                    : $N_CHECKS  (failing: $N_CHECK_FAIL)"
  echo "failed workflow runs (logs)   : $N_FAILRUNS"
  echo "completeness                  : $COMPLETE"
  echo "----------------------------------------------------------------"
  echo "WORKSPACE: $WS"
} | tee "$WS/summary.txt"
