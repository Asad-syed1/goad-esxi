#!/usr/bin/env bash
# Verify an archive against a sha256sum-format checksum file.
# Usage: ./tools/verify-archive.sh goad-esxi-guide.zip checksums/SHA256SUMS.txt
set -euo pipefail

archive="${1:?usage: $0 <archive> <SHA256SUMS.txt>}"
sums="${2:?usage: $0 <archive> <SHA256SUMS.txt>}"
name="$(basename "$archive")"

expected="$(grep -v '^[[:space:]]*#' "$sums" | awk -v n="$name" '{f=$2; sub(/^\*/,"",f)} f==n {print tolower($1)}' | head -n1)"
[ -n "$expected" ] || { echo "No checksum entry for '$name' in $sums" >&2; exit 2; }

if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$archive" | awk '{print $1}')"
else
  actual="$(shasum -a 256 "$archive" | awk '{print $1}')"
fi

echo "Expected: $expected"
echo "Actual:   $actual"
if [ "$actual" = "$expected" ]; then echo "OK"; exit 0; fi
echo "MISMATCH - do not use this archive"; exit 1
