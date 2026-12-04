#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/envfile: loading and writing the .env (A10).

load test_helper

setup() {
  STEPS="vars"
  setup_project
  schema <<'SCHEMA'
# Proyecto de prueba
# ---

# --- Aplicación ---
# Nivel de registro
# @type=enum(DEBUG, INFO)
LOG_LEVEL=INFO

# Modelo de embeddings (vacío: sin modelo)
EMBEDDINGS_MODEL=qwen3-embedding:0.6b

# --- Claves ---
# @sensitive @generate=hex(16)
JWT_SECRET=

# --- Red ---
# @type=port
PORT=8080
SCHEMA
}

@test "load: a key that is present and empty is empty; an absent key keeps its default" {
  printf "EMBEDDINGS_MODEL=\nLOG_LEVEL='DEBUG'\n" > .env
  wz_loaded 'echo "[$LOG_LEVEL] [$EMBEDDINGS_MODEL] [$PORT] [$JWT_SECRET] exists=$_WIZARD_ENV_EXISTS"'
  assert_success
  assert_equal "$output" "[DEBUG] [] [8080] [] exists=1"
}

@test "load: without a .env every variable has its default" {
  wz_loaded 'echo "[$LOG_LEVEL] [$EMBEDDINGS_MODEL] [$PORT] exists=$_WIZARD_ENV_EXISTS"'
  assert_success
  assert_equal "$output" "[INFO] [qwen3-embedding:0.6b] [8080] exists=0"
}

@test "load: defaults replace whatever the environment had under the same name" {
  export LOG_LEVEL=FROM_ENVIRONMENT PORT=1
  wz_loaded 'echo "[$LOG_LEVEL] [$PORT]"'
  assert_success
  assert_equal "$output" "[INFO] [8080]"
}

@test "load: quotes of any kind, comments and repeated keys (the last one wins)" {
  cat > .env <<'ENV'
# a comment
LOG_LEVEL=INFO
LOG_LEVEL="DEBUG"   # inline comment
EMBEDDINGS_MODEL='with $dollar and spaces'
PORT=9090 # comment
ENV
  wz_loaded 'echo "[$LOG_LEVEL] [$EMBEDDINGS_MODEL] [$PORT]"'
  assert_success
  assert_equal "$output" '[DEBUG] [with $dollar and spaces] [9090]'
}

@test "load: values are data and are never evaluated" {
  cat > .env <<'ENV'
EMBEDDINGS_MODEL='$(touch pwned) `touch pwned` ${HOME}'
ENV
  wz_loaded 'echo "$EMBEDDINGS_MODEL"'
  assert_success
  assert_equal "$output" '$(touch pwned) `touch pwned` ${HOME}'
  [[ ! -e pwned ]]
}

@test "load: the previous values are remembered" {
  printf "PORT='9090'\n" > .env
  wz_loaded 'PORT=1; echo "${_WIZARD_PREVIOUS[PORT]} ${_WIZARD_PREVIOUS[LOG_LEVEL]-absent}"'
  assert_success
  assert_equal "$output" "9090 absent"
}

@test "write: sections and variables in schema order, always in single quotes" {
  wz_loaded 'JWT_SECRET=abc123; EMBEDDINGS_MODEL=""; _wizard_envfile_write'
  assert_success
  run cat .env
  assert_equal "${lines[0]%% el *}" "# Test Project · generado por wizard $(cat "$WIZARD_ROOT/VERSION")"
  [[ "${lines[0]}" =~ el\ [0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9]{2}:[0-9]{2}$ ]]
  run grep -v '^# .*generado\|^# Valores' .env
  assert_equal "$output" "
# --- Aplicación ---
LOG_LEVEL='INFO'
EMBEDDINGS_MODEL=''

# --- Claves ---
JWT_SECRET='abc123'

# --- Red ---
PORT='8080'"
}

@test "write: empty values are respected through a reload" {
  wz_loaded 'EMBEDDINGS_MODEL=""; JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  wz_loaded 'echo "[$EMBEDDINGS_MODEL]"; _wizard_envfile_write'
  assert_success
  assert_output_contains "[]"
  run grep "^EMBEDDINGS_MODEL=" .env
  assert_equal "$output" "EMBEDDINGS_MODEL=''"
}

@test "write: keys the schema does not know are kept verbatim at the end" {
  cat > .env <<'ENV'
# old comment that is dropped
HAND_ADDED=keep me
LOG_LEVEL='DEBUG'
OTHER="quoted # value"
HAND_EMPTY=
ENV
  wz_loaded 'JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  run cat .env
  assert_output_contains "# --- Otras variables (añadidas a mano; el asistente las conserva) ---"
  assert_output_contains "LOG_LEVEL='DEBUG'"
  refute_output_contains "old comment"
  run tail -n 3 .env
  assert_equal "$output" 'HAND_ADDED=keep me
OTHER="quoted # value"
HAND_EMPTY='
  # And they survive any number of rewrites, once.
  wz_loaded '_wizard_envfile_write'
  wz_loaded '_wizard_envfile_write'
  assert_equal "$(grep -c '^HAND_ADDED=' .env)" 1
  assert_equal "$(grep -c 'Otras variables' .env)" 1
}

@test "write: without unknown keys there is no extra section" {
  wz_loaded 'JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  run cat .env
  refute_output_contains "Otras variables"
}

@test "write: variables before the first section come first, without a title" {
  schema <<'SCHEMA'
TOP=1

# --- Sección ---
INSIDE=2
SCHEMA
  wz_loaded '_wizard_envfile_write'
  assert_success
  run sed -n '3,$p' .env
  assert_equal "$output" "
TOP='1'

# --- Sección ---
INSIDE='2'"
}

@test "write: the file has mode WIZARD_ENV_MODE (600 by default)" {
  wz_loaded 'JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  assert_equal "$(stat -c %a .env)" 600
  wz_loaded 'umask 022; _wizard_envfile_write'
  assert_equal "$(stat -c %a .env)" 600
  export WIZARD_ENV_MODE=640
  wz_loaded '_wizard_envfile_write'
  assert_success
  assert_equal "$(stat -c %a .env)" 640
}

@test "write: WIZARD_ENV_FILE may live in another directory" {
  mkdir -p deploy
  export WIZARD_ENV_FILE=deploy/production.env
  wz_loaded 'PORT=9999; JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  [[ ! -e .env ]]
  run grep "^PORT=" deploy/production.env
  assert_equal "$output" "PORT='9999'"
  export WIZARD_ENV_FILE=missing-dir/.env
  wz_loaded '_wizard_envfile_write'
  assert_failure 1
  assert_output_contains "No existe el directorio"
}

@test "write: the previous file is copied with mode 600 before it is replaced" {
  printf "PORT='1111'\n" > .env
  chmod 644 .env
  wz_loaded 'PORT=2222; JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  assert_output_contains "Copia del fichero anterior: .env.bak."
  local -a copies=(.env.bak.*)
  assert_equal "${#copies[@]}" 1
  [[ "${copies[0]}" =~ ^\.env\.bak\.[0-9]{8}-[0-9]{6}$ ]]
  assert_equal "$(cat "${copies[0]}")" "PORT='1111'"
  assert_equal "$(stat -c %a "${copies[0]}")" 600
  run grep "^PORT=" .env
  assert_equal "$output" "PORT='2222'"
}

@test "write: the first write makes no copy" {
  wz_loaded 'JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  run ls -A
  refute_output_contains ".env.bak"
}

@test "write: only the WIZARD_BACKUPS most recent copies are kept" {
  printf "PORT='1'\n" > .env
  local stamp
  for stamp in 20200101-000001 20200101-000002 20200101-000003 20200101-000004; do
    echo "old $stamp" > ".env.bak.$stamp"
  done
  wz_loaded 'JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  run bash -c 'ls .env.bak.* | sort'
  assert_equal "${#lines[@]}" 3
  assert_equal "${lines[0]}" ".env.bak.20200101-000003"
  assert_equal "${lines[1]}" ".env.bak.20200101-000004"

  export WIZARD_BACKUPS=1
  wz_loaded '_wizard_envfile_write'
  assert_success
  run bash -c 'ls .env.bak.* | wc -l'
  assert_equal "$output" 1
}

@test "write: WIZARD_BACKUPS=0 keeps no copies" {
  printf "PORT='1'\n" > .env
  export WIZARD_BACKUPS=0
  wz_loaded 'JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  run ls -A
  refute_output_contains ".env.bak"
}

@test "write: a value with a single quote is rejected, by name, and nothing changes" {
  printf "PORT='1111'\n" > .env
  wz_loaded "JWT_SECRET=\"s3cr3t'value\"; _wizard_envfile_write"
  assert_failure 1
  assert_output_contains "JWT_SECRET lleva una comilla simple"
  assert_output_contains "No se ha cambiado nada"
  refute_output_contains "s3cr3t"
  assert_equal "$(cat .env)" "PORT='1111'"
  assert_equal "$(find . -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | tr '\n' ' ')" ".env .env.schema env.sh setup "
}

@test "write: a value with a line break is rejected and nothing changes" {
  wz_loaded 'EMBEDDINGS_MODEL=$'"'"'two\nlines'"'"'; _wizard_envfile_write'
  assert_failure 1
  assert_output_contains "EMBEDDINGS_MODEL ocupa más de una línea"
  [[ ! -e .env ]]
}

@test "write: the replacement is atomic and leaves no temporary files" {
  printf "PORT='1111'\n" > .env
  local inode_before inode_after
  inode_before="$(stat -c %i .env)"
  wz_loaded 'PORT=2222; JWT_SECRET=k; _wizard_envfile_write'
  assert_success
  inode_after="$(stat -c %i .env)"
  # A rename, not an in-place rewrite: readers see the old or the new file.
  [[ "$inode_before" != "$inode_after" ]]
  run bash -c 'ls -A | grep -v "^\.env$\|^\.env\.bak\.\|^\.env\.schema$\|^env\.sh$\|^setup$"'
  assert_equal "$output" ""
}

@test "write: if the file cannot be completed the previous one stays" {
  printf "PORT='1111'\n" > .env
  mkdir bin
  printf '#!/bin/sh\nexit 1\n' > bin/mv
  chmod +x bin/mv
  export FAKE_BIN="$PWD/bin"
  wz_loaded 'trap _wizard_cleanup EXIT; PATH="$FAKE_BIN:$PATH"; PORT=2222; JWT_SECRET=k; _wizard_envfile_write'
  assert_failure
  assert_equal "$(cat .env)" "PORT='1111'"
  run bash -c 'ls -A | grep "^\.\.env\." || true'
  assert_equal "$output" ""
}

@test "write then load gives back the same values" {
  wz_loaded '
    LOG_LEVEL=DEBUG
    EMBEDDINGS_MODEL="a b \$c #d \"e\" \\f"
    JWT_SECRET="+/=abc"
    PORT=65535
    _wizard_envfile_write
  '
  assert_success
  wz_loaded 'printf "%s\n" "$LOG_LEVEL" "$EMBEDDINGS_MODEL" "$JWT_SECRET" "$PORT"'
  assert_success
  assert_equal "$output" 'DEBUG
a b $c #d "e" \f
+/=abc
65535'
}

@test "write: repeating a run without changes keeps every value" {
  wz_loaded '_wizard_secrets_fill; _wizard_envfile_write'
  assert_success
  local first second
  first="$(grep -v '^# ' .env)"
  wz_loaded '_wizard_secrets_fill; echo "generated=${#_WIZARD_GENERATED[@]}"; _wizard_envfile_write'
  assert_success
  assert_output_contains "generated=0"
  second="$(grep -v '^# ' .env)"
  assert_equal "$first" "$second"
  [[ "$(grep '^JWT_SECRET=' .env)" =~ ^JWT_SECRET=\'[0-9a-f]{32}\'$ ]]
}
