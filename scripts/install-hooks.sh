#!/usr/bin/env bash
# One-time per clone: use the repo's hooks in .githooks (pre-commit: guardrails, pre-push: fast verify).
cd "$(git rev-parse --show-toplevel)" || exit 1
chmod +x .githooks/* scripts/*.sh
git config core.hooksPath .githooks
echo "Hooks installed: pre-commit runs scripts/guardrails.sh, pre-push runs scripts/verify.sh --fast."
