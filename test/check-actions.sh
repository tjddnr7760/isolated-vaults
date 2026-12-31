#!/usr/bin/env bash
# script/check-actions.sh 테스트
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

# T1.1.1 모두 hash 로 적으면 통과
echo "      - uses: actions/checkout@$(printf 'a%.0s' {1..40}) # v4" >"$dir/ci.yml"
bash "$root/script/check-actions.sh" "$dir"

# T1.1.2 버전 이름이 있으면 실패하고 그 줄을 보여 줌
echo "      - uses: actions/checkout@v4" >>"$dir/ci.yml"
if out=$(bash "$root/script/check-actions.sh" "$dir" 2>/dev/null); then
    echo "T1.1.2 버전 이름이 통과함" >&2
    exit 1
fi
[[ "$out" == *":2:"*"actions/checkout@v4" ]]
echo "check-actions: 2 passed"
