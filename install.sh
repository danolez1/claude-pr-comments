#!/bin/bash
# claude-pr-comments installer
# Usage: curl -fsSL <raw-url>/install.sh | bash
# Or:    ./install.sh (from cloned repo)

set -euo pipefail

CLAUDE_DIR="$HOME/.claude"
SKILLS_DIR="$CLAUDE_DIR/skills/pr-comments"
SCRIPTS_DIR="$SKILLS_DIR/scripts"
COMMANDS_DIR="$CLAUDE_DIR/commands"
REPO_URL="https://raw.githubusercontent.com/danolez1/claude-pr-comments/main"

if [ -f "$(dirname "$0")/skills/pr-comments/SKILL.md" ] 2>/dev/null; then
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  SOURCE="local"
else
  SCRIPT_DIR=$(mktemp -d)
  SOURCE="remote"
  echo "Downloading claude-pr-comments..."
  mkdir -p "$SCRIPT_DIR/skills/pr-comments/scripts" "$SCRIPT_DIR/commands"
  curl -fsSL "$REPO_URL/skills/pr-comments/SKILL.md" -o "$SCRIPT_DIR/skills/pr-comments/SKILL.md"
  curl -fsSL "$REPO_URL/skills/pr-comments/scripts/collect_pr.sh" -o "$SCRIPT_DIR/skills/pr-comments/scripts/collect_pr.sh"
  curl -fsSL "$REPO_URL/commands/pr-comments.md" -o "$SCRIPT_DIR/commands/pr-comments.md"
  echo ""
fi

echo "Installing claude-pr-comments..."
echo ""

mkdir -p "$SCRIPTS_DIR"
cp "$SCRIPT_DIR/skills/pr-comments/SKILL.md" "$SKILLS_DIR/"
cp "$SCRIPT_DIR/skills/pr-comments/scripts/collect_pr.sh" "$SCRIPTS_DIR/"
chmod +x "$SCRIPTS_DIR/collect_pr.sh"
echo "[1/2] Skill installed (/pr-comments) with collect_pr.sh script"

mkdir -p "$COMMANDS_DIR"
cp "$SCRIPT_DIR/commands/pr-comments.md" "$COMMANDS_DIR/"
echo "[2/2] Command installed (/pr-comments)"

if [ "$SOURCE" = "remote" ]; then
  rm -rf "$SCRIPT_DIR"
fi

echo ""
echo "=== claude-pr-comments installed ==="
echo ""
echo "Usage: invoke /pr-comments in any Claude Code session."
echo "Pass: PR number, URL, or nothing (uses current branch)."
echo "Requires: gh CLI authenticated, jq installed."
