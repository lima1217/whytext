#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-module-cache}"
SWIFTPM_CACHE_PATH="${SWIFTPM_CACHE_PATH:-/tmp/swiftpm-cache}"

echo "==> Build"
swift build --cache-path "$SWIFTPM_CACHE_PATH"

echo "==> Core smoke tests"
swift run --cache-path "$SWIFTPM_CACHE_PATH" WhyTextCoreSmokeTests

echo "==> State-machine tests"
swift run --cache-path "$SWIFTPM_CACHE_PATH" WhyTextStateMachineTests

echo "==> UI audit"
python3 scripts/ux-audit.py

echo "==> State audit"
python3 scripts/state-audit.py

echo "==> Shell scripts"
bash -n scripts/*.sh
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck -S warning scripts/*.sh
else
    echo "shellcheck not installed; skipping shellcheck" >&2
fi
