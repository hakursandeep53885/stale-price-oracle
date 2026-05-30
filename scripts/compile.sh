#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${ROOT}/build"

if ! command -v solc >/dev/null 2>&1; then
    printf 'solc not found\n' >&2
    exit 1
fi

mkdir -p "$OUT"
solc --version
solc --bin --abi "${ROOT}/PriceOracle.sol" -o "$OUT" --overwrite
printf 'wrote %s\n' "$OUT"
