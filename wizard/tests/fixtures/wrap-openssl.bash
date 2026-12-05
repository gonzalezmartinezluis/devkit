#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
#
# Wrapper of the real openssl for the tests (installed as "openssl" by
# wrap_openssl in test_helper.bash). Logs the arguments of every call to
# $OPENSSL_LOG (passwords go through the environment, so none is logged)
# and runs the real openssl ($WRAP_OPENSSL_REAL). WRAP_OPENSSL_MODE:
#
#   plain       nothing else
#   jdktrust    "pkcs12 -help" lists -jdktrust, and calls with it drop the
#               option before running the real one, which may lack it
#   nojdktrust  "pkcs12 -help" does not list -jdktrust
set -uo pipefail

printf '%s\n' "$*" >> "${OPENSSL_LOG:-/dev/null}"

if [[ "${1-} ${2-}" == "pkcs12 -help" ]]; then
  help="$("$WRAP_OPENSSL_REAL" pkcs12 -help 2>&1)"
  case "${WRAP_OPENSSL_MODE-plain}" in
    jdktrust)
      printf '%s\n -jdktrust val       Mark certificate in PKCS#12 store as trusted for JDK compatibility\n' \
        "$help" >&2
      ;;
    nojdktrust) grep -v -- -jdktrust <<< "$help" >&2 ;;
    *) printf '%s\n' "$help" >&2 ;;
  esac
  exit 0
fi

args=()
while (( $# > 0 )); do
  if [[ "$1" == -jdktrust && "${WRAP_OPENSSL_MODE-plain}" == jdktrust ]]; then
    shift 2
    continue
  fi
  args+=("$1")
  shift
done
exec "$WRAP_OPENSSL_REAL" "${args[@]}"
