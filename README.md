# claude-pr-comments

Exhaustive PR comment collector for Claude Code. Pulls every comment surface with full pagination, verifies each against the current codebase, and drafts fixes in the working tree.

## What It Does

Collects all 4 comment surfaces (separately paginated) plus CI status:

| Surface | What |
|---------|------|
| Issue comments | Top-level conversation tab |
| Reviews | Review summaries (APPROVED/CHANGES_REQUESTED/COMMENTED) |
| Review comments | Inline diff comments (REST) |
| Review threads | Inline comments with resolved/outdated status (GraphQL) |

Then for each unresolved thread:
- Reads the current file at the referenced path/line
- Classifies: Still valid / Already addressed / Outdated / Discussion
- Drafts the fix in the working tree (no commit, no push)

Also pulls CI failures with full error logs and diagnoses fixes.

## Installation

### npx (one command)

```bash
npx claude-pr-comments
```

### curl

```bash
curl -fsSL https://raw.githubusercontent.com/danolez1/claude-pr-comments/main/install.sh | bash
```

### Clone

```bash
git clone https://github.com/danolez1/claude-pr-comments.git
cd claude-pr-comments && ./install.sh
```

## Usage

In any Claude Code session:

```
/pr-comments 6881
/pr-comments https://github.com/owner/repo/pull/6881
/pr-comments          # uses current branch's PR
```

## Requirements

- `gh` CLI (authenticated)
- `jq`

## How It Works

The bundled `collect_pr.sh` script:
1. Resolves PR from argument (number, URL, or current branch)
2. Paginates every surface in parallel
3. Pulls failed CI run logs
4. Cross-checks collected counts against GitHub's reported totals
5. Reports completeness (OK or INCOMPLETE with specific surface failures)

The skill then:
1. Verifies each comment against current code (not trusting isResolved/isOutdated)
2. Produces structured report with clickable file:line references
3. Drafts fixes for all "Still valid" items
4. Never commits, pushes, or posts to GitHub

## License

MIT
