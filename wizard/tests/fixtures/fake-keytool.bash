#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
#
# Fake keytool for the tests (installed as "keytool" by fake_keytool in
# test_helper.bash). Logs every call to $FAKE_KEYTOOL_LOG, saying whether
# the password variable was in the environment (never its value), and
# keeps a "store" in plain text: a first line with the digest of its
# password, then one line per certificate.
#
#   -importcert -noprompt -alias A -file F -keystore K -storetype PKCS12 -storepass:env VAR
#   -list -storetype PKCS12 -keystore K -storepass:env VAR   (0 if VAR opens K)
set -uo pipefail

command="${1-}"
args="$*"
store="" file="" alias="" var=""
while (( $# > 0 )); do
  case "$1" in
    -keystore) store="$2"; shift ;;
    -file) file="$2"; shift ;;
    -alias) alias="$2"; shift ;;
    -storepass:env) var="$2"; shift ;;
  esac
  shift
done
pass=""
if [[ -n "$var" ]]; then
  pass="${!var-}"
fi
if [[ -n "$pass" ]]; then
  printf '%s | password in the environment: yes\n' "$args" >> "${FAKE_KEYTOOL_LOG:-/dev/null}"
else
  printf '%s | password in the environment: no\n' "$args" >> "${FAKE_KEYTOOL_LOG:-/dev/null}"
  echo "keytool error: java.lang.Exception: Keystore password must be at least 6 characters" >&2
  exit 1
fi
digest="$(printf '%s' "$pass" | sha256sum)"
digest="FAKE-PKCS12 ${digest%% *}"

case "$command" in
  -importcert)
    if [[ -e "$store" ]]; then
      if [[ "$(head -n 1 "$store")" != "$digest" ]]; then
        echo "keytool error: java.io.IOException: keystore password was incorrect" >&2
        exit 1
      fi
    else
      echo "$digest" > "$store"
    fi
    printf '%s %s\n' "$alias" "$(openssl x509 -noout -subject -in "$file")" >> "$store"
    echo "Certificate was added to keystore"
    ;;
  -list)
    [[ -f "$store" && "$(head -n 1 "$store")" == "$digest" ]] || exit 1
    ;;
esac
exit 0
