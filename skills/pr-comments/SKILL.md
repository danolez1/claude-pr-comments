---
name: pr-comments
description: >-
  Use when the user wants to collect, gather, audit, sweep, or fully review ALL
  feedback on a GitHub pull request — every inline diff comment, top-level
  conversation comment, review summary, and resolved/unresolved review thread —
  fully paginated so nothing is missed. The skill pulls all comment surfaces,
  reports thread status (resolved / unresolved / outdated), pulls CI/check
  status with failure logs, verifies each comment against the CURRENT codebase
  to say whether it still applies, produces a per-comment report with the fix
  required, and drafts those fixes in the working tree (no commit, no push).
  Trigger on phrases like "collect all the PR comments", "get every review
  thread", "what feedback is on my PR", "go through all the review comments and
  fix them", "check my PR comments and CI", "address the review feedback",
  "summarize the PR conversation", "/pr-comments", and even when the user only
  gives a PR number or URL or just says "my PR" or "the PR". Prefer this skill
  over ad-hoc `gh pr view` because that command silently omits resolved-thread
  status and paginates only the first page.
---

# PR Comments — exhaustive collection, verification, and fix drafting

## What this does

Pulls **every** comment surface on a pull request with full pagination, so no
feedback is silently dropped (the #1 failure mode of casual `gh` usage). Then it
cross-checks each comment against the current code, gathers CI/check failures
with their logs, and produces an actionable report — followed by draft fixes in
the working tree.

A PR has four distinct, separately-paginated comment surfaces. Missing any one
means missing real reviewer feedback:

| Surface | What it is | Why it matters |
|---|---|---|
| Issue comments | Top-level "Conversation" tab comments | General discussion, decisions, requests |
| Reviews | Review summaries (APPROVED / CHANGES_REQUESTED / COMMENTED) | The verdict + summary-level asks |
| Review comments | Inline comments anchored to diff lines | The bulk of actionable feedback |
| Review threads | Inline comments **with resolved/outdated status** (GraphQL only) | Tells you what's still open vs handled |

The bundled script collects all four plus CI, so you never have to remember the
endpoints or the pagination flags.

## Step 1 — Collect everything

Run the collector. It resolves the PR (conversation-mentioned PR → explicit
arg → current branch), paginates every surface, pulls CI logs, and verifies the
collected thread count against GitHub's reported total.

```bash
~/.claude/skills/pr-comments/scripts/collect_pr.sh [PR_NUMBER_OR_URL]
```

- No argument → the PR for the current git branch.
- A number (e.g. `6881`) → that PR in the current repo.
- A full `https://github.com/owner/repo/pull/N` URL → any PR in any repo.

If the user named a PR earlier in the conversation, pass that number/URL.

The script prints a summary with counts and a `completeness` line, then
`WORKSPACE: <dir>`. **Read the `completeness` line.** If it is anything other
than `OK` it begins with `INCOMPLETE:` and names what fell short — a surface
whose fetch failed, a collected count below the total GitHub reports, or a
thread with >100 replies that was truncated. Surface that to the user before
proceeding; "nothing uncollected" is the whole point, and a fetch that failed
is reported as a failed surface rather than silently as zero comments.

The workspace contains:

```
pr.json              # PR metadata (title, head sha, base, author, state)
issue_comments.json  # conversation-tab comments
reviews.json         # review summaries + states
review_comments.json # inline comments (REST, has diff_hunk)
review_threads.json  # inline comments WITH isResolved/isOutdated (primary source)
checks.json          # check-runs (name, conclusion, output.title/summary)
statuses.json        # legacy commit statuses (external CI)
runs.json            # workflow runs for the head SHA
logs/run-<id>.log    # failed-step logs for each failed run
summary.txt          # the printed summary
```

`review_threads.json` is the **primary** source for inline feedback because it
carries resolution status. Use `review_comments.json` only as a completeness
cross-check (REST sometimes exposes a field GraphQL omits, and vice versa).

## Step 2 — Verify each comment against the current codebase

For every **unresolved** thread (and any resolved one the user wants confirmed),
determine whether the concern still applies *right now*. This is what turns a
comment dump into something useful.

For each thread node in `review_threads.json`:

1. Note `path`, `line`, the comment `body`, and `diffHunk` (the code the
   reviewer was looking at).
2. Open the current file at that path and read around that line.
3. Classify the thread as one of:
   - **Still valid** — the issue the reviewer raised is present in current code.
   - **Already addressed** — the code now does what the reviewer asked (common
     when a thread is unresolved but the author fixed it without resolving).
   - **Outdated / moved** — the code changed so the comment no longer maps
     cleanly (GitHub's `isOutdated` is a hint, but verify against real code, not
     just the flag).
   - **Discussion / non-actionable** — a question, ack, or praise needing no code
     change.

Read the actual code — do not trust `isResolved`/`isOutdated` alone. A thread
left unresolved out of habit may already be fixed; a "resolved" thread may have
regressed. The verification is the value-add.

## Step 3 — CI / check failures

From `checks.json` (and `statuses.json` for external CI), list every check whose
`conclusion` is `failure`, `timed_out`, or `cancelled`. For each:

- Report the check `name` and `output.title` / `output.summary`.
- Open the matching `logs/run-<id>.log` and extract the **actual error lines**
  (test failures, tsc errors, eslint/prettier violations, build errors). Quote
  them exactly — don't paraphrase error output.
- Diagnose the root cause and state the fix.

If `logs/` is empty but checks failed, the failure came from a non-Actions
status (external CI); report what `statuses.json` shows and link `target_url`.

## Step 4 — Report (inline)

Print the report directly in the conversation. Use this structure:

```
# PR #<n> — <title>
<url>  ·  <state>  ·  base ← head

## Status
- Reviews: <n approved>, <n changes-requested>, <n commented>
- Threads: <total> total · <unresolved> unresolved · <outdated> outdated
- CI: <n passing> / <n total> checks  (<n failing> failing)
- Completeness: <OK | the mismatch/warning from the script>

## Inline review threads
For each thread (unresolved first, then resolved):
### [UNRESOLVED] path/to/file.ts:42   — @reviewer
> the comment text (quote replies too if a back-and-forth)
**Verification:** Still valid | Already addressed | Outdated | Discussion — one line of evidence from the current code.
**Fix required:** concrete action, or "none".

## Conversation comments
- @author: summary of the point, and whether it needs action.

## Review summaries
- @reviewer [CHANGES_REQUESTED]: the summary-level asks.

## CI failures
### <check name> — FAILED
```<exact error lines from the log>```
**Cause:** ...
**Fix:** ...

## Required fixes (checklist)
1. file:line — what to change (maps to thread/CI item above)
2. ...
```

Use clickable `path/to/file.ts:42` references. Put unresolved + still-valid items
first; they're the actionable core. Order the final checklist by file so related
fixes batch together.

## Step 5 — Draft the fixes

After the report, **draft the fixes in the working tree** for every item marked
"Still valid" with a concrete fix. This is editing files only:

- Make the smallest change that satisfies the reviewer's actual point. Match
  surrounding style; respect the repo's CLAUDE.md conventions.
- Do **not** address items classified "Already addressed", "Outdated", or
  "Discussion" — note them in the report and move on.
- For CI failures (lint/format/type/test), apply the fix the same way.
- After drafting, show a concise diff summary grouped by file and map each change
  back to the thread or CI item it resolves.

**Do not commit, do not push, do not post anything to GitHub.** No replying to
threads, no resolving threads, no PR comments. The user reviews the drafted
changes and decides what to commit. (This respects the standing rules: never
commit/push without explicit instruction, never take external actions without
approval.) If the user explicitly asks you to reply to or resolve threads later,
that's a separate, separately-approved action.

## Notes & edge cases

- **Pagination is the point.** The script paginates every surface; never fall
  back to `gh pr view` (first page only) or a single non-paginated `gh api`
  call. If the completeness check flags a truncated thread (>100 replies — very
  rare), re-pull that one thread's comments by cursor-paginating the inner
  `comments(first:100, after:$cursor)` connection. GraphQL caps `first` at 100,
  so you walk the `after` cursor page by page — a bigger page size is not an
  option — until `pageInfo.hasNextPage` is false, then claim the set complete.
- **Forks:** the comment APIs live on the base repo; the script targets the base
  repo automatically when given a URL.
- **No CI yet / draft PR:** `checks.json` may be empty — report "no checks
  reported for this commit" rather than implying success.
- **Large log files:** grep for error markers (`Error`, `FAIL`, `✕`, `error TS`,
  `error  `) instead of dumping whole logs into the report.
- **Auth:** the script exits early with a clear message if `gh` is
  unauthenticated; tell the user to run `gh auth login`.
