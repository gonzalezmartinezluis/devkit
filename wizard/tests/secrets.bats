#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/secrets: the six generators of A8 and in-memory generation.

load test_helper

setup() { setup_project; }

# Generates COUNT values and checks each one against a regular expression.
assert_format() {
  local kind="$1" size="$2" regex="$3" value
  export KIND="$kind" SIZE="$size"
  wz 'for _ in 1 2 3 4 5 6 7 8; do wizard_generate "$KIND" "$SIZE"; done'
  assert_success
  assert_equal "${#lines[@]}" 8
  for value in "${lines[@]}"; do
    [[ "$value" =~ $regex ]] || { echo "$kind($size) gave a value with the wrong format" >&2; return 1; }
  done
  # Eight draws that are all equal mean the generator is not random.
  [[ "$(printf '%s\n' "${lines[@]}" | sort -u | wc -l)" -gt 1 ]]
}

@test "hex(n): n random bytes as 2n hexadecimal characters" {
  assert_format hex 32 '^[0-9a-f]{64}$'
  assert_format hex 1 '^[0-9a-f]{2}$'
}

@test "base64(n): n bytes in standard base64, one line" {
  assert_format base64 32 '^[A-Za-z0-9+/]{43}=$'
  assert_format base64 48 '^[A-Za-z0-9+/]{64}$'
  assert_format base64 100 '^[A-Za-z0-9+/]{134}==$'
}

@test "urlsafe(n): n bytes in URL-safe base64 without padding" {
  assert_format urlsafe 32 '^[A-Za-z0-9_-]{43}$'
  assert_format urlsafe 100 '^[A-Za-z0-9_-]{134}$'
}

@test "password(n): n characters of [A-Za-z0-9]" {
  assert_format password 24 '^[A-Za-z0-9]{24}$'
  assert_format password 200 '^[A-Za-z0-9]{200}$'
}

@test "digits(n): n digits and the first one is not 0" {
  assert_format digits 6 '^[1-9][0-9]{5}$'
  export KIND=digits SIZE=1
  wz 'for _ in $(seq 40); do wizard_generate digits 1; done'
  assert_success
  refute_output_contains 0
}

@test "readable(n): n unambiguous characters in groups of 5" {
  assert_format readable 20 '^[abcdefghjkmnpqrstuvwxyz2-9]{5}(-[abcdefghjkmnpqrstuvwxyz2-9]{5}){3}$'
  assert_format readable 12 '^[abcdefghjkmnpqrstuvwxyz2-9]{5}-[abcdefghjkmnpqrstuvwxyz2-9]{5}-[abcdefghjkmnpqrstuvwxyz2-9]{2}$'
  assert_format readable 5 '^[abcdefghjkmnpqrstuvwxyz2-9]{5}$'
}

@test "generated values never carry quotes or blanks" {
  wz 'for kind in hex base64 urlsafe password digits readable; do wizard_generate "$kind" 64; done'
  assert_success
  [[ "$output" != *"'"* && "$output" != *'"'* && "$output" != *" "* ]]
}

@test "wizard_generate rejects unknown generators and sizes" {
  wz 'wizard_generate uuid 4'
  assert_failure 1
  assert_output_contains "generador desconocido"
  wz 'wizard_generate hex 0'
  assert_failure 1
  wz 'wizard_generate hex 99999'
  assert_failure 1
  wz 'wizard_generate hex abc'
  assert_failure 1
  wz 'wizard_generate hex'
  assert_failure 1
}

@test "a failing openssl is an error, not an empty secret" {
  mkdir bin
  printf '#!/bin/sh\nexit 1\n' > bin/openssl
  chmod +x bin/openssl
  export FAKE_BIN="$PWD/bin"
  for kind in hex base64 urlsafe password digits readable; do
    export KIND="$kind"
    wz 'PATH="$FAKE_BIN:$PATH"; wizard_generate "$KIND" 16'
    assert_failure 1
    assert_output_contains "no se han podido obtener bytes aleatorios"
  done
}

@test "base64 encoding matches RFC 4648" {
  # The test vectors of the RFC: "", f, fo, foo, foob, fooba, foobar.
  wz '
    for hex in "" 66 666f 666f6f 666f6f62 666f6f6261 666f6f626172 00 ffffff 00ff10; do
      _wizard_secrets_hex_to_base64 "$hex"
      echo "[$REPLY]"
    done
  '
  assert_success
  assert_equal "$output" "[]
[Zg==]
[Zm8=]
[Zm9v]
[Zm9vYg==]
[Zm9vYmE=]
[Zm9vYmFy]
[AA==]
[////]
[AP8Q]"
}

@test "base64 encoding agrees with the base64 of coreutils on random input" {
  local size
  for size in 1 2 3 16 31 32 33 100; do
    export SIZE="$size"
    wz '
      _wizard_secrets_random_hex "$SIZE"
      hex="$REPLY"
      _wizard_secrets_hex_to_base64 "$hex"
      expected="$(printf "%s" "$hex" | sed "s/../\\\\x&/g" | { read -r escaped; printf "%b" "$escaped"; } | base64 -w 0)"
      [[ "$REPLY" == "$expected" ]] || { echo "mismatch for $SIZE bytes"; exit 1; }
    '
    assert_success
  done
}

@test "every generator draws from the single source of randomness" {
  # With the source replaced by a counter, the output of each generator is
  # fully determined: nothing else provides randomness.
  wz '
    _wizard_secrets_random_hex() {
      local i
      REPLY=""
      for (( i = 0; i < $1; i++ )); do printf -v REPLY "%s%02x" "$REPLY" "$(( i * 7 % 256 ))"; done
    }
    for kind in hex base64 urlsafe password digits readable; do
      wizard_generate "$kind" 8
    done
  '
  assert_success
  assert_equal "$output" "00070e151c232a31
AAcOFRwjKjE=
AAcOFRwjKjE
AHOVcjqx
10741852
ahry7-env"
}

@test "the core names its source of randomness in one place only" {
  run grep -rn "openssl" "$WIZARD_LIB/core" "$WIZARD_LIB/wizard.sh"
  assert_success
  assert_equal "${#lines[@]}" 1
  assert_output_contains "core/secrets.sh"
  assert_output_contains "openssl rand -hex"
}

@test "empty @generate variables are generated in memory; existing ones are kept" {
  schema <<'SCHEMA'
# @sensitive @generate=hex(16)
API_KEY=

# @sensitive @generate=readable(10)
INITIAL_PASSWORD=

PLAIN=value
SCHEMA
  printf "API_KEY='0123456789abcdef0123456789abcdef'\nINITIAL_PASSWORD=''\nPLAIN='value'\n" > .env
  wz_loaded '
    _wizard_secrets_fill
    [[ "$API_KEY" == 0123456789abcdef0123456789abcdef ]]
    [[ "$INITIAL_PASSWORD" =~ ^[a-z2-9]{5}-[a-z2-9]{5}$ ]]
    echo "generated: ${_WIZARD_GENERATED[*]}"
  '
  assert_success
  assert_equal "$output" "generated: INITIAL_PASSWORD"
}

@test "generating twice changes nothing the second time" {
  schema <<'SCHEMA'
# @sensitive @generate=urlsafe(32)
TOKEN=
SCHEMA
  wz_loaded '
    _wizard_secrets_fill
    first="$TOKEN"
    _wizard_secrets_fill
    [[ "$TOKEN" == "$first" && ${#_WIZARD_GENERATED[@]} -eq 0 ]]
  '
  assert_success
  assert_equal "$output" ""
}
