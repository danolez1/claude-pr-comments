#!/usr/bin/env node
// claude-pr-comments installer
// Usage: npx claude-pr-comments

const fs = require('fs');
const path = require('path');

const HOME = process.env.HOME || process.env.USERPROFILE;
const CLAUDE_DIR = path.join(HOME, '.claude');
const SKILLS_DIR = path.join(CLAUDE_DIR, 'skills', 'pr-comments');
const SCRIPTS_DIR = path.join(SKILLS_DIR, 'scripts');
const COMMANDS_DIR = path.join(CLAUDE_DIR, 'commands');
const PKG_ROOT = path.resolve(__dirname, '..');

function mkdirp(dir) {
  fs.mkdirSync(dir, { recursive: true });
}

console.log('');
console.log('Installing claude-pr-comments...');
console.log('');

// Install skill
mkdirp(SCRIPTS_DIR);
fs.copyFileSync(
  path.join(PKG_ROOT, 'skills', 'pr-comments', 'SKILL.md'),
  path.join(SKILLS_DIR, 'SKILL.md')
);
fs.copyFileSync(
  path.join(PKG_ROOT, 'skills', 'pr-comments', 'scripts', 'collect_pr.sh'),
  path.join(SCRIPTS_DIR, 'collect_pr.sh')
);
fs.chmodSync(path.join(SCRIPTS_DIR, 'collect_pr.sh'), 0o755);
console.log('[1/2] Skill installed (/pr-comments) with collect_pr.sh script');

// Install command
mkdirp(COMMANDS_DIR);
fs.copyFileSync(
  path.join(PKG_ROOT, 'commands', 'pr-comments.md'),
  path.join(COMMANDS_DIR, 'pr-comments.md')
);
console.log('[2/2] Command installed (/pr-comments)');

console.log('');
console.log('=== claude-pr-comments installed ===');
console.log('');
console.log('Usage: invoke /pr-comments in any Claude Code session.');
console.log('Pass: PR number, URL, or nothing (uses current branch).');
console.log('Requires: gh CLI authenticated, jq installed.');
console.log('');
