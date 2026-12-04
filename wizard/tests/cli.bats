#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Command line of 0.1.0: help, version, list and how arguments are handled.

load test_helper

setup() {
  STEPS="mail vars"
  setup_project
  roles mail <<'ROLES'
# @required @type=enum(none, smtp)
MAIL_MODE=none
# @sensitive
MAIL_PASSWORD=
# @computed @type=enum(starttls, tls, none)
MAIL_TLS=
ROLES
  schema <<'SCHEMA'
# --- Aplicación ---
# Nombre del organismo
# @required
ORG_NAME=Ayuntamiento de Ejemplo

# @ask @type=number(min=5, max=480)
SESSION_MINUTES=60

# @sensitive @generate=hex(32) @regenerate=never
JWT_SECRET=

# @computed @type=url
PUBLIC_URL=

# --- Correo ---
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none

# @ask @type=boolean @values(true=1, false=0)
FOUR_EYES=0
SCHEMA
}

@test "help: lists commands, options, the project's steps with their titles, and files" {
  step mail <<'STEP'
wizard_step_title "Correo saliente"
STEP
  run ./env.sh help
  assert_success
  assert_output_contains "Test Project · asistente de instalación (wizard $(cat "$WIZARD_ROOT/VERSION"))"
  assert_output_contains "Uso: ./env.sh [opciones] [orden | paso…]"
  local word
  for word in check renew example list "scaffold <módulo>…" version help \
    "--answers FICHERO" --yes --dry-run "--regenerate[=VAR,…]" --no-color \
    .env.schema .env.example "setup/" "Códigos de salida"; do
    assert_output_contains "$word"
  done
  [[ "$output" =~ mail\ +Correo\ saliente ]]
  [[ "$output" =~ vars\ +Datos\ de\ la\ aplicación ]]
}

@test "help: still works when the steps cannot be loaded" {
  sed -i 's/^wizard_steps .*/wizard_steps ghost vars/' env.sh
  run ./env.sh help
  assert_success
  assert_output_contains "  ghost vars"
  assert_output_contains "no se han podido cargar"
}

@test "the options of the assistant are not accepted by the other commands" {
  local command
  for command in check list example version; do
    run ./env.sh "$command" --yes --dry-run
    assert_failure 2
    assert_output_contains "La orden «$command» no admite --yes, --dry-run: son opciones del asistente."
  done
  echo "A=1" > answers.env
  run ./env.sh check --answers answers.env
  assert_failure 2
  run ./env.sh list --regenerate
  assert_failure 2
}

@test "help: -h and --help are the same, and need no schema" {
  rm .env.schema
  run ./env.sh help
  local expected="$output"
  run ./env.sh -h
  assert_success
  assert_equal "$output" "$expected"
  run ./env.sh --help
  assert_equal "$output" "$expected"
  run ./env.sh list --help
  assert_equal "$output" "$expected"
}

@test "version: shows the version of wizard" {
  run ./env.sh version
  assert_success
  assert_equal "$output" "Test Project · wizard $(cat "$WIZARD_ROOT/VERSION")"
}

@test "version: a copy with a manifest is verified" {
  mkdir -p vendor
  cp -r "$WIZARD_LIB" vendor/wizard
  cp "$WIZARD_ROOT/VERSION" vendor/wizard/VERSION
  (cd vendor/wizard && find . -type f -printf '%P\0' | LC_ALL=C sort -z | xargs -0 sha256sum > ../MANIFEST.tmp)
  mv vendor/MANIFEST.tmp vendor/wizard/MANIFEST.sha256
  sed -i "s|^source .*|source vendor/wizard/wizard.sh|" env.sh
  run ./env.sh version
  assert_success
  assert_output_contains "La copia de wizard coincide con su manifiesto"

  echo "# local change" >> vendor/wizard/core/ui.sh
  rm vendor/wizard/VERSION
  echo "echo injected" > vendor/wizard/modules/extra.sh
  echo "x" > vendor/wizard/.hidden
  run ./env.sh version
  assert_success
  assert_output_contains "no coincide con su manifiesto"
  assert_output_contains "core/ui.sh: modificado o ausente"
  assert_output_contains "VERSION: modificado o ausente"
  assert_output_contains "modules/extra.sh: no está en el manifiesto"
  assert_output_contains ".hidden: no está en el manifiesto"
  refute_output_contains "wizard.sh: "
  refute_output_contains "MANIFEST.sha256: no está"
}

@test "version: the manifest is what sha256sum prints, sorted, with relative paths" {
  # This is the format install.sh must write (A17).
  mkdir -p vendor
  cp -r "$WIZARD_LIB" vendor/wizard
  (cd vendor/wizard && find . -type f -printf '%P\0' | LC_ALL=C sort -z | xargs -0 sha256sum > ../MANIFEST.tmp)
  mv vendor/MANIFEST.tmp vendor/wizard/MANIFEST.sha256
  run head -n 1 vendor/wizard/MANIFEST.sha256
  [[ "$output" =~ ^[0-9a-f]{64}\ \ [^./] ]]
  sed -i "s|^source .*|source vendor/wizard/wizard.sh|" env.sh
  run ./env.sh version
  assert_success
  assert_output_contains "La copia de wizard coincide con su manifiesto"
  echo "garbage line" >> vendor/wizard/MANIFEST.sha256
  run ./env.sh version
  assert_output_contains "línea no válida en el manifiesto"
}

@test "list: one row per variable, with role, section, type and marks" {
  run ./env.sh list
  assert_success
  assert_output_contains "Test Project · variables de .env.schema"
  [[ "$output" =~ NOMBRE\ +PAPEL\ +SECCIÓN\ +TIPO\ +MARCAS ]]
  [[ "$output" =~ ORG_NAME\ +-\ +Aplicación\ +string\ +obligatoria ]]
  [[ "$output" =~ SESSION_MINUTES\ +-\ +Aplicación\ +number\(min=5,\ max=480\)\ +se\ pregunta ]]
  [[ "$output" =~ JWT_SECRET\ +-\ +Aplicación\ +string\ +secreta,\ generada\ hex\(32\),\ no\ se\ regenera ]]
  [[ "$output" =~ PUBLIC_URL\ +-\ +Aplicación\ +url\ +calculada ]]
  [[ "$output" =~ SMTP_AUTH_METHOD\ +MAIL_MODE\ +Correo\ +enum\(none,\ smtp\) ]]
  [[ "$output" =~ FOUR_EYES\ +-\ +Correo\ +boolean\ +se\ pregunta,\ valores\ propios ]]
}

@test "list: shows the roles nobody linked, and only those" {
  run ./env.sh list
  assert_success
  assert_output_contains "Papeles sin enlazar (no están en el .env):"
  [[ "$output" =~ MAIL_PASSWORD\ +mail\ +string\ +secreto ]]
  [[ "$output" =~ MAIL_TLS\ +mail\ +enum\(starttls,\ tls,\ none\)\ +calculado ]]
  local after="${output#*Papeles sin enlazar}"
  [[ "$after" != *MAIL_MODE* ]]
}

@test "list: without unlinked roles there is no second table" {
  STEPS="vars"
  setup_project
  printf 'A=1\n' > .env.schema
  run ./env.sh list
  assert_success
  refute_output_contains "Papeles sin enlazar"
}

@test "list: never shows values, neither defaults nor the ones in the .env" {
  printf "ORG_NAME='Zx9-org'\nJWT_SECRET='Zx9-secret'\n" > .env
  run ./env.sh list
  assert_success
  refute_output_contains "Zx9"
  refute_output_contains "Ayuntamiento"
}

@test "list: columns stay aligned in any locale" {
  local locale line
  for locale in C C.UTF-8; do
    LC_ALL="$locale" run ./env.sh list
    assert_success
    # TIPO starts at the same column in the heading and in every row.
    line="${lines[1]}"
    local prefix="${line%%TIPO*}"
    local width
    width="$(printf '%s' "$prefix" | LC_ALL=C.UTF-8 wc -m)"
    local row
    row="$(printf '%s\n' "${lines[@]}" | grep '^SMTP_AUTH_METHOD')"
    [[ "$(printf '%s' "${row%%enum*}" | LC_ALL=C.UTF-8 wc -m)" -eq "$width" ]]
    row="$(printf '%s\n' "${lines[@]}" | grep '^ORG_NAME')"
    [[ "$(printf '%s' "${row%%string*}" | LC_ALL=C.UTF-8 wc -m)" -eq "$width" ]]
  done
}

@test "output has no colour codes when it is not a terminal, with --no-color or NO_COLOR" {
  run ./env.sh example
  [[ "$output" != *$'\033'* ]]
  run ./env.sh --no-color check
  assert_success
  [[ "$output" != *$'\033'* ]]
  NO_COLOR=1 run ./env.sh nonsense
  [[ "$output" != *$'\033'* ]]
}

@test "colours are used on a terminal unless --no-color or NO_COLOR say otherwise" {
  command -v script > /dev/null || skip "script(1) is not available"
  run script -qec "./env.sh example" /dev/null
  [[ "$output" == *$'\033[0;32m'* ]]
  run script -qec "./env.sh --no-color example" /dev/null
  [[ "$output" != *$'\033['* ]]
  run script -qec "NO_COLOR=1 ./env.sh example" /dev/null
  [[ "$output" != *$'\033['* ]]
}

@test "usage errors end with code 2" {
  run ./env.sh nonsense
  assert_failure 2
  assert_output_contains "Orden o paso desconocido: nonsense"
  assert_output_contains "Ayuda: ./env.sh help"
  run ./env.sh --frobnicate list
  assert_failure 2
  assert_output_contains "Opción desconocida: --frobnicate"
  run ./env.sh list extra
  assert_failure 2
  assert_output_contains "La orden «list» no lleva argumentos"
}

@test "wizard_project is mandatory and takes one line" {
  sed -i '/^wizard_project/d' env.sh
  run ./env.sh list
  assert_failure 1
  assert_output_contains "Falta wizard_project"
  wz 'wizard_project ""'
  assert_failure 1
  wz 'wizard_project $'"'"'two\nlines'"'"''
  assert_failure 1
}

@test "wizard_steps rejects reserved, repeated and malformed names" {
  local name
  for name in check renew example list scaffold help version; do
    export NAME="$name"
    wz 'wizard_steps domain "$NAME"'
    assert_failure 1
    assert_output_contains "«$name» es un nombre reservado"
  done
  wz 'wizard_steps domain vars four-eyes; echo "${_WIZARD_STEPS[*]}"'
  assert_success
  assert_equal "$output" "domain vars four-eyes"
  wz 'wizard_steps domain mail domain'
  assert_failure 1
  assert_output_contains "el paso «domain» está repetido"
  wz 'wizard_steps Domain'
  assert_failure 1
  wz 'wizard_steps "four eyes"'
  assert_failure 1
  wz 'wizard_steps ../etc'
  assert_failure 1
}

@test "core settings are validated" {
  WIZARD_BACKUPS=many run ./env.sh list
  assert_failure 1
  assert_output_contains "WIZARD_BACKUPS"
  WIZARD_ENV_MODE=rw run ./env.sh list
  assert_failure 1
  assert_output_contains "WIZARD_ENV_MODE"
}

@test "core/ never mentions what belongs to modules" {
  run grep -rniE 'docker|compose|nginx|openssl x509|keytool|certbot' "$WIZARD_LIB/core"
  assert_failure 1
  # Nor the names modules give to their roles and settings.
  run grep -rnE 'MAIL_|PKI_|TLS_|MTLS_|GRAFANA|LETSENCRYPT|KEYSTORE|GPU_|DOMAIN_NAME' "$WIZARD_LIB/core"
  assert_failure 1
  # Nor any role or setting of the modules that ship with wizard.
  local name
  for name in $(sed -n 's/^\([A-Z_][A-Z0-9_]*\)=.*/\1/p' "$WIZARD_LIB"/modules/*.roles) \
    $(sed -n 's/^: "\${\(WIZARD_[A-Z0-9_]*\):\{0,1\}=.*/\1/p' "$WIZARD_LIB"/modules/*.sh); do
    run grep -rnw "$name" "$WIZARD_LIB/core"
    assert_failure 1
  done
}

@test "core/ never loads anything from modules/" {
  run grep -rnE '(source|\.) .*modules/' "$WIZARD_LIB/core"
  assert_failure 1
}

@test "every source file carries the licence identifier" {
  local file
  while IFS= read -r file; do
    grep -q '^# SPDX-License-Identifier: EUPL-1.2$' "$file" || { echo "missing SPDX line: $file" >&2; return 1; }
  done < <(find "$WIZARD_ROOT/lib" "$WIZARD_ROOT/tests" -type f \( -name '*.sh' -o -name '*.bash' -o -name '*.bats' \))
}

@test "the library runs with nothing but the tools of A2" {
  # bash, coreutils, util-linux (flock), grep, sed and openssl: no awk, find,
  # cmp, diff, python...
  local tool path
  mkdir tools
  for tool in bash env flock grep sed openssl \
    basename cat chgrp chmod cp date dirname mktemp mv realpath rm sha256sum stat; do
    # From the system directories, not from PATH: a wrapper found there
    # would need tools of its own.
    path="$(PATH=/usr/bin:/bin command -v "$tool")"
    ln -s "$path" "tools/$tool"
  done
  mkdir -p vendor
  cp -r "$WIZARD_LIB" vendor/wizard
  cp "$WIZARD_ROOT/VERSION" vendor/wizard/VERSION
  (cd vendor/wizard && find . -type f -printf '%P\0' | LC_ALL=C sort -z | xargs -0 sha256sum > ../MANIFEST.tmp)
  mv vendor/MANIFEST.tmp vendor/wizard/MANIFEST.sha256
  sed -i "s|^source .*|source vendor/wizard/wizard.sh|" env.sh
  printf "ORG_NAME='x'\n" > .env
  local command
  step mail <<'STEP'
mail_apply() {
  echo data > source.txt
  wizard_install_file source.txt installed.txt --mode 640 --group "$(stat -c %g .)" --backup
  wizard_path_in_repo installed.txt
}
mail_renew() { wizard_install_file source.txt installed.txt; }
STEP
  local command
  for command in version help list example "scaffold mail" --yes "--yes --regenerate" "--yes mail" check renew; do
    # shellcheck disable=SC2086
    PATH="$PWD/tools" run ./env.sh $command
    assert_success
    refute_output_contains "command not found"
    refute_output_contains "orden no encontrada"
  done
  [[ -s .env && -s installed.txt ]]
}
