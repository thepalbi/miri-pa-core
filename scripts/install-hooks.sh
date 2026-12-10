#!/usr/bin/env bash
# Point Git at the versioned hooks in .githooks/.
#
# Run once after cloning:
#   ./scripts/install-hooks.sh

set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

git config core.hooksPath .githooks
chmod +x .githooks/*

echo "Git hooks installed: core.hooksPath=.githooks"
echo "The pre-push hook checks RTL formatting with slang-format."
