#!/bin/sh
# Point git at the repo's tracked hooks (pre-commit guard).
git -C "${CLAUDE_PROJECT_DIR:-.}" config core.hooksPath .claude/hooks/git 2>/dev/null || true
