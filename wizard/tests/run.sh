#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
#
# Runs ShellCheck and the bats suite. Development only: neither tool is
# needed on the servers where projects are installed.
#
# Usage: tests/run.sh [bats arguments]
set -Eeuo pipefail
cd "$(dirname "$0")/.."

missing=0
for tool in shellcheck bats; do
  if ! command -v "$tool" > /dev/null; then
    echo "[!] $tool is not installed (needed for development: ShellCheck and bats-core >= 1.10)." >&2
    missing=1
  fi
done
if (( missing )); then
  exit 1
fi

bats_version="$(bats --version)"
bats_version="${bats_version#Bats }"
IFS=. read -r bats_major bats_minor _ <<< "$bats_version"
if (( bats_major < 1 || (bats_major == 1 && bats_minor < 10) )); then
  echo "[!] bats-core >= 1.10 is required (found $bats_version)." >&2
  exit 1
fi

echo "==> shellcheck"
mapfile -t sources < <(
  find lib tests templates examples install.sh \
    -type f \( -name '*.sh' -o -name '*.bash' -o -name '*.bats' \) 2> /dev/null | sort
)
shellcheck --external-sources "${sources[@]}"
echo "ok: ${#sources[@]} files"

echo "==> bats"
if (( $# > 0 )); then
  bats "$@"
else
  bats tests
fi
