#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/types: every type of A5, with values it accepts and rejects.

load test_helper

setup() { setup_project; }

# check_type SPEC VALUE: status 0 if VALUE matches, 1 if not (the reason is
# printed), 3 if SPEC itself is not a valid type.
check_type() {
  export SPEC="$1" VALUE="$2"
  wz '
    _wizard_type_parse "$SPEC" || { echo "$REPLY"; exit 3; }
    _wizard_type_normalize "$_WIZARD_TYPE_NAME" "$VALUE"
    _wizard_type_check "$_WIZARD_TYPE_NAME" "$_WIZARD_TYPE_ARGS" "$REPLY" || { echo "$REPLY"; exit 1; }
  '
}

accepts() {
  local spec="$1" value
  shift
  for value in "$@"; do
    check_type "$spec" "$value"
    [[ "$status" -eq 0 ]] || { echo "$spec should accept «$value»: $output" >&2; return 1; }
  done
}

rejects() {
  local spec="$1" value
  shift
  for value in "$@"; do
    check_type "$spec" "$value"
    [[ "$status" -eq 1 ]] || { echo "$spec should reject «$value» (status $status): $output" >&2; return 1; }
  done
}

bad_type() {
  check_type "$1" x
  [[ "$status" -eq 3 ]] || { echo "«$1» should not be a valid type (status $status): $output" >&2; return 1; }
}

@test "string: accepts any single line" {
  accepts string "hola" "con espacios y \$ símbolos" "ñ"
  rejects string $'dos\nlineas'
}

@test "number: integers only" {
  accepts number 0 7 -3 007 123456789012345
  rejects number 1.5 abc 1e3 "1 2" 1234567890123456 +5 --1
}

@test "number: min and max, each on its own" {
  accepts "number(min=5, max=480)" 5 60 480
  rejects "number(min=5, max=480)" 4 481 -5
  accepts "number(min=0)" 0 99999
  rejects "number(min=0)" -1
  accepts "number(max=10)" 10 -50
  rejects "number(max=10)" 11
  accepts "number(min=-10,max=-1)" -10 -1
  rejects "number(min=-10,max=-1)" 0 -11
}

@test "number: leading zeros are decimal, not octal" {
  accepts "number(min=8, max=9)" 08 009
}

@test "number: malformed limits are not a type" {
  bad_type "number(min=a)"
  bad_type "number(5, 10)"
  bad_type "number(min=5, min=6)"
  bad_type "number(min=10, max=5)"
  bad_type "number(step=2)"
}

@test "boolean: true or false" {
  accepts boolean true false
  rejects boolean True FALSE 1 0 yes si
}

@test "port: 1 to 65535" {
  accepts port 1 80 443 65535
  rejects port 0 65536 -1 80a 8.0 100000
}

@test "publish: port or IPv4:port" {
  accepts publish 443 8080 127.0.0.1:8443 192.168.1.10:443 0.0.0.0:80
  rejects publish 0 70000 256.1.1.1:80 1.2.3:80 host:80 127.0.0.1: :80 1.2.3.4:0 "1.2.3.4:80:90x"
}

@test "domain: host names, lowercased" {
  accepts domain portal.tuorganismo.es localhost a.b-c.d xn--espaa-rta.es PORTAL.Example.ES
  rejects domain "-a.es" "a-.es" "a..es" "a_b.es" "http://a.es" "a.es/" "con espacio.es" ".es"
  export SPEC=domain VALUE=PORTAL.Example.ES
  wz '_wizard_type_normalize domain "$VALUE"; echo "$REPLY"'
  assert_equal "$output" "portal.example.es"
}

@test "domain: labels up to 63 characters, 253 in total" {
  local label63 label64
  label63="$(printf 'a%.0s' {1..63})"
  label64="${label63}a"
  accepts domain "$label63.es"
  rejects domain "$label64.es"
  rejects domain "$label63.$label63.$label63.$label63.es"
}

@test "url: http or https with a host" {
  accepts url http://a.es https://portal.tuorganismo.es/ https://a.es:8443/ruta?x=1#y http://10.0.0.1:11434 https://login.microsoftonline.com/tenant/oauth2/v2.0/token
  rejects url ftp://a.es a.es https:// "https://a.es/con espacio" https:///ruta //a.es "https://-a.es"
}

@test "email: ASCII addresses" {
  accepts email admin@tuorganismo.es a.b+c@sub.example.org "o'brien@example.org" "user!#\$%&*/=?^_{|}~-@example.org" A@B.ES
  rejects email admin @tuorganismo.es admin@ admin@localhost "a b@x.es" admín@x.es admin@x.es. \
    a@b@c.es admin@x..es admin@-x.es admin@españa.es "admin@x.es "
}

@test "timezone: Region/City that exists in the zone database" {
  mkdir -p zoneinfo/Europe zoneinfo/America/Argentina
  touch zoneinfo/Europe/Madrid zoneinfo/America/Argentina/Buenos_Aires
  export _WIZARD_ZONEINFO_DIR="$PWD/zoneinfo"
  accepts timezone Europe/Madrid America/Argentina/Buenos_Aires
  rejects timezone Europe/Atlantis Madrid "Europe/" "../etc/passwd" "Europe/Ma drid"
}

@test "timezone: without a zone database only the format is checked" {
  export _WIZARD_ZONEINFO_DIR="$PWD/no-such-dir"
  accepts timezone Europe/Madrid Europe/Atlantis
  rejects timezone Madrid
}

@test "timezone: UTC is valid on any machine, with or without a zone database" {
  mkdir -p zoneinfo/Europe
  touch zoneinfo/Europe/Madrid
  export _WIZARD_ZONEINFO_DIR="$PWD/zoneinfo"
  accepts timezone UTC
  rejects timezone utc GMT CET Etc
  export _WIZARD_ZONEINFO_DIR="$PWD/no-such-dir"
  accepts timezone UTC Etc/UTC
  rejects timezone utc GMT
}

@test "enum: one of the listed values" {
  accepts "enum(DEBUG, INFO, WARNING, ERROR)" DEBUG ERROR
  rejects "enum(DEBUG, INFO, WARNING, ERROR)" debug TRACE "DEBUG "
  accepts "enum(gemma4:12b,a/b,c.d,e+f,g@h)" gemma4:12b a/b g@h
}

@test "enum: malformed lists are not a type" {
  bad_type "enum"
  bad_type "enum()"
  bad_type "enum(a,,b)"
  bad_type "enum(a, b,)"
  bad_type "enum(a, a)"
  bad_type "enum(a b, c)"
  bad_type 'enum(a, "b")'
}

@test "unknown types and stray arguments are rejected" {
  bad_type integer
  bad_type "string(3)"
  bad_type "port(80)"
  bad_type "Number"
  bad_type ""
}

@test "the reason of a rejection never shows the value" {
  local spec
  for spec in number boolean port publish domain url email timezone "enum(a, b)" "number(min=1, max=2)"; do
    check_type "$spec" "S3cr3t_Zx9!"
    assert_failure 1
    refute_output_contains "S3cr3t_Zx9"
    [[ -n "$output" ]]
  done
}
