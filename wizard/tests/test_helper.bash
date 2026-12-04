# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Shared helpers of the bats suite. Every test works in its own temporary
# project and drives the library the way a real env.sh does.

# SC2154: "status" and "output" are set by the "run" of bats.
# shellcheck disable=SC2154

WIZARD_ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
WIZARD_LIB="$WIZARD_ROOT/lib"
export WIZARD_ROOT WIZARD_LIB

# Steps listed by the env.sh of the test project; set it before
# setup_project to load role files.
STEPS="vars"

# Creates an empty project in the test's temporary directory and enters it.
setup_project() {
  local name
  for name in "${!WIZARD_@}"; do
    case "$name" in
      WIZARD_ROOT | WIZARD_LIB) ;;
      *) unset "$name" ;;
    esac
  done
  unset NO_COLOR
  PROJECT="$BATS_TEST_TMPDIR/project"
  mkdir -p "$PROJECT/setup"
  cd "$PROJECT" || return 1
  cat > env.sh <<SCRIPT
#!/usr/bin/env bash
set -Eeuo pipefail
cd "\$(dirname "\$0")"
source "$WIZARD_LIB/wizard.sh"

wizard_project "Test Project"
wizard_steps $STEPS
wizard_run "\$@"
SCRIPT
  chmod +x env.sh
  # Every listed step needs its file; a test that wants code in it writes
  # the file afterwards with "step".
  for name in $STEPS; do
    if [[ "$name" != vars ]]; then
      : > "setup/$name.sh"
    fi
  done
}

# Writes the file of a step of the test project from stdin.
step() { cat > "setup/$1.sh"; }

# Runs the assistant as if stdin were a terminal, typing the given lines.
# Usage: type_answers "line 1" "line 2" ... -- [env.sh arguments]
type_answers() {
  local -a typed=()
  while (( $# > 0 )) && [[ "$1" != -- ]]; do
    typed+=("$1")
    shift
  done
  shift || true
  run bash -c 'printf "%s\n" "${@:2}" | _WIZARD_ASSUME_TTY=1 ./env.sh $1' type "$*" "${typed[@]}"
}

# The .env without its dated heading and without secret values.
env_body() { grep -v '^# .*generado por wizard\|^# Valores entre' "${1:-.env}"; }

# Writes the project's schema from stdin.
schema() { cat > .env.schema; }

# Writes the role file of a module of the test project from stdin.
roles() { cat > "setup/$1.roles"; }

# Runs a snippet with the library loaded, under the strict mode of env.sh.
wz() {
  run bash -c '
    set -Eeuo pipefail
    source "$1/wizard.sh"
    wizard_project "Test Project"
    read -r -a _steps <<< "$2"
    wizard_steps "${_steps[@]}"
    eval "$3"
  ' wz "$WIZARD_LIB" "$STEPS" "$1"
}

# Runs a snippet after loading the schema, its defaults and the .env.
wz_loaded() {
  wz "_wizard_schema_require; _wizard_schema_apply_defaults; _wizard_envfile_load; $1"
}

assert_success() {
  if [[ "$status" -ne 0 ]]; then
    echo "expected success, got status $status" >&2
    echo "$output" >&2
    return 1
  fi
}

assert_failure() {
  local expected="${1-}"
  if [[ "$status" -eq 0 ]] || [[ -n "$expected" && "$status" -ne "$expected" ]]; then
    echo "expected failure${expected:+ with status $expected}, got status $status" >&2
    echo "$output" >&2
    return 1
  fi
}

assert_output_contains() {
  if [[ "$output" != *"$1"* ]]; then
    echo "expected output to contain: $1" >&2
    echo "$output" >&2
    return 1
  fi
}

refute_output_contains() {
  if [[ "$output" == *"$1"* ]]; then
    echo "expected output not to contain: $1" >&2
    echo "$output" >&2
    return 1
  fi
}

assert_equal() {
  if [[ "$1" != "$2" ]]; then
    echo "expected: $2" >&2
    echo "actual:   $1" >&2
    return 1
  fi
}

# Writes the schema from stdin and expects loading it to fail with an
# error at .env.schema:LINE that contains TEXT.
assert_schema_error() {
  schema
  run ./env.sh list
  assert_failure 1
  assert_output_contains ".env.schema:$1: "
  assert_output_contains "$2"
  assert_output_contains "No se ha cambiado nada"
}

# Puts the fake docker of tests/fixtures/fake-docker.bash first in PATH and
# logs its calls to $FAKE_DOCKER_LOG. Also a stand-in for the Docker socket.
fake_docker() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cp "$WIZARD_ROOT/tests/fixtures/fake-docker.bash" "$BATS_TEST_TMPDIR/bin/docker"
  chmod +x "$BATS_TEST_TMPDIR/bin/docker"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  FAKE_DOCKER_LOG="$BATS_TEST_TMPDIR/docker.log"
  : > "$FAKE_DOCKER_LOG"
  FAKE_SOCKET="$BATS_TEST_TMPDIR/docker.sock"
  : > "$FAKE_SOCKET"
  export PATH FAKE_DOCKER_LOG FAKE_SOCKET
}

# The PKI of a test project is ../pki, next to the project. Run as root,
# the suite would give it the group of root, which the module pki refuses:
# then the test directory and the project get another group, which a PKI
# made in them inherits (setgid). Smaller CA keys keep the suite fast.
# Call it after setup_project.
pki_test_group() {
  if [[ "$(id -g)" == 0 ]]; then
    chgrp 65534 "$BATS_TEST_TMPDIR" "$PROJECT"
    chmod g+s "$BATS_TEST_TMPDIR" "$PROJECT"
  fi
  PKI="$(realpath -m "$BATS_TEST_TMPDIR/pki")"
  FILES="$BATS_TEST_TMPDIR/files"
  mkdir -p "$FILES"
  export WIZARD_PKI_CA_BITS=2048 PKI FILES
}

# Permission bits of a file, in octal, without setuid, setgid or sticky.
mode_of() { printf '%o\n' $(( 8#$(stat -c %a "$1") & 8#777 )); }

# The SHA-256 fingerprint of a certificate, as openssl prints it.
fingerprint_of() { openssl x509 -noout -fingerprint -sha256 -in "$1"; }

# A CA of an organisation, for the tests: $FILES/NAME.crt and NAME.key.
make_ca() {
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$FILES/$1.key" -out "$FILES/$1.crt" -subj "/CN=$1" \
    -days 365 -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign 2> /dev/null
}

# A certificate as an organisation hands it over: $FILES/NAME.crt and
# NAME.key, valid for CN. DAYS -1: already expired (openssl allows no less). With CA
# (made by make_ca), it is signed by that CA and carries it behind (the
# chain); without it, it is self-signed.
# Usage: make_cert NAME CN DAYS [CA]
make_cert() {
  local name="$1" cn="$2" days="$3" ca="${4-}"
  openssl req -new -newkey rsa:2048 -nodes -keyout "$FILES/$name.key" -subj "/CN=$cn" \
    -out "$FILES/$name.csr" 2> /dev/null
  printf 'subjectAltName=DNS:%s\n' "$cn" > "$FILES/$name.ext"
  if [[ -n "$ca" ]]; then
    openssl x509 -req -in "$FILES/$name.csr" -CA "$FILES/$ca.crt" -CAkey "$FILES/$ca.key" \
      -set_serial "0x$(openssl rand -hex 8)" -days "$days" -extfile "$FILES/$name.ext" -out "$FILES/$name.crt" 2> /dev/null
    cat "$FILES/$ca.crt" >> "$FILES/$name.crt"
  else
    openssl x509 -req -in "$FILES/$name.csr" -signkey "$FILES/$name.key" -days "$days" \
      -extfile "$FILES/$name.ext" -out "$FILES/$name.crt" 2> /dev/null
  fi
  rm -f "$FILES/$name.csr" "$FILES/$name.ext"
}

# The name of the most recent copy of the PKI (.backup/<date>).
newest_backup() {
  local -a copies=("$PKI"/.backup/*/)
  copies=("${copies[@]%/}")
  printf '%s\n' "${copies[-1]##*/}"
}

# Puts first in PATH a wrapper of the real openssl that logs its arguments
# to $OPENSSL_LOG (tests/fixtures/wrap-openssl.bash). MODE: plain (the
# default), jdktrust or nojdktrust: whether "pkcs12 -jdktrust" seems to be
# there, whatever the real openssl has.
wrap_openssl() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cp "$WIZARD_ROOT/tests/fixtures/wrap-openssl.bash" "$BATS_TEST_TMPDIR/bin/openssl"
  chmod +x "$BATS_TEST_TMPDIR/bin/openssl"
  WRAP_OPENSSL_REAL="$(PATH=/usr/bin:/bin command -v openssl)"
  WRAP_OPENSSL_MODE="${1:-plain}"
  OPENSSL_LOG="$BATS_TEST_TMPDIR/openssl.log"
  : > "$OPENSSL_LOG"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export PATH WRAP_OPENSSL_REAL WRAP_OPENSSL_MODE OPENSSL_LOG
}

# Puts first in PATH the fake keytool of tests/fixtures/fake-keytool.bash,
# which logs its calls to $FAKE_KEYTOOL_LOG.
fake_keytool() {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cp "$WIZARD_ROOT/tests/fixtures/fake-keytool.bash" "$BATS_TEST_TMPDIR/bin/keytool"
  chmod +x "$BATS_TEST_TMPDIR/bin/keytool"
  FAKE_KEYTOOL_LOG="$BATS_TEST_TMPDIR/keytool.log"
  : > "$FAKE_KEYTOOL_LOG"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export PATH FAKE_KEYTOOL_LOG
}

# A folder with links to the tools of A2 (and those named), to run with
# PATH set to it alone, followed by the folder of the fakes. Outputs:
# TOOLS, a PATH.
# Usage: tools_path [TOOL...]
tools_path() {
  local tool dir="$BATS_TEST_TMPDIR/tools"
  mkdir -p "$dir"
  for tool in bash env flock grep sed openssl basename cat chgrp chmod cp date dirname head id \
    mkdir mktemp mv realpath rm sha256sum stat "$@"; do
    ln -sf "$(PATH=/usr/bin:/bin command -v "$tool")" "$dir/$tool"
  done
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  TOOLS="$BATS_TEST_TMPDIR/bin:$dir"
}
