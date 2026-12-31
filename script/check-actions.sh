#!/usr/bin/env bash
# commit hash 로 고정하지 않은 GitHub Actions 가 있으면 그 줄을 보여 주고 실패
set -euo pipefail

dir="${1:-.github/workflows}"
uses=$(grep -rnE '^[[:space:]]*(-[[:space:]]+)?uses:' "$dir")

if grep -vE 'uses:[[:space:]]*[^@[:space:]]+@[0-9a-f]{40}([[:space:]]|$)' <<<"$uses"; then
    echo "commit hash 로 고정하지 않은 action" >&2
    exit 1
fi
