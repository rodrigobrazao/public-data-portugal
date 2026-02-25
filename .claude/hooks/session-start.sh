#!/bin/bash
set -euo pipefail

# Only run in remote environments (Claude Code on the web)
if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

# Install HTML validation tool
npm install -g htmlhint

# Install Markdown linter
npm install -g markdownlint-cli
