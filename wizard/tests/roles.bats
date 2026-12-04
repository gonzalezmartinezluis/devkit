#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Roles (@role) and stored values (@values): the project names its
# variables, modules work with role names and standard values.

load test_helper

setup() {
  STEPS="mail vars"
  setup_project
  roles mail <<'ROLES'
# Método de envío
# Sin correo, la aplicación no envía avisos.
# @required @type=enum(none, smtp, relay, oauth2)
MAIL_MODE=none

# Servidor de correo
# @example=smtp.tuorganismo.es
MAIL_HOST=

# Puerto del servidor de correo
# @type=port
MAIL_PORT=587

# Contraseña del correo
# @sensitive
MAIL_PASSWORD=

# Cifrado de la conexión
# @computed @type=enum(starttls, tls, none)
MAIL_TLS=

# Clave del panel de correo
# @sensitive @generate=password(24)
MAIL_PANEL_PASSWORD=
ROLES
}

mail_schema() {
  schema <<'SCHEMA'
# --- Correo saliente ---
# Cómo se envía el correo
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none

# @role=MAIL_HOST
SMTP_HOST=

# @role=MAIL_PASSWORD @required
SMTP_PASS=

# @role=MAIL_PANEL_PASSWORD @generate=hex(16) @regenerate=never
PANEL_KEY=

# --- Revisión ---
# Cuatro ojos
# @ask @type=boolean @values(true=1, false=0)
FOUR_EYES=0
SCHEMA
}

@test "a linked variable takes its type, secrecy and texts from the role" {
  mail_schema
  wz '
    _wizard_schema_require
    echo "type: ${_WIZARD_ATTR[var.SMTP_AUTH_METHOD.type]}(${_WIZARD_ATTR[var.SMTP_AUTH_METHOD.type_args]})"
    echo "own label: ${_WIZARD_ATTR[var.SMTP_AUTH_METHOD.label]}"
    echo "role label: ${_WIZARD_ATTR[var.SMTP_HOST.label]}"
    echo "sensitive: ${_WIZARD_ATTR[var.SMTP_PASS.sensitive]} required: ${_WIZARD_ATTR[var.SMTP_PASS.required]}"
    echo "generate: ${_WIZARD_ATTR[var.PANEL_KEY.generate]} ${_WIZARD_ATTR[var.PANEL_KEY.regenerate]}"
    echo "code: ${_WIZARD_CODE[SMTP_AUTH_METHOD]} ${_WIZARD_CODE[SMTP_PASS]} ${_WIZARD_CODE[FOUR_EYES]}"
  '
  assert_success
  assert_output_contains "type: enum(none,smtp,relay,oauth2)"
  assert_output_contains "own label: Cómo se envía el correo"
  assert_output_contains "role label: Servidor de correo"
  assert_output_contains "sensitive: 1 required: 1"
  assert_output_contains "generate: hex:16 never"
  assert_output_contains "code: MAIL_MODE MAIL_PASSWORD FOUR_EYES"
}

@test "in code, linked variables are globals named after the role" {
  mail_schema
  printf "SMTP_AUTH_METHOD='smtp'\nSMTP_HOST='smtp.example.org'\nSMTP_PASS='x'\nPANEL_KEY='y'\nFOUR_EYES='1'\n" > .env
  wz_loaded '
    echo "MAIL_MODE=$MAIL_MODE MAIL_HOST=$MAIL_HOST FOUR_EYES=$FOUR_EYES"
    echo "project names unset: ${SMTP_AUTH_METHOD-unset} ${SMTP_HOST-unset}"
    echo "previous: ${_WIZARD_PREVIOUS[MAIL_MODE]} ${_WIZARD_PREVIOUS[FOUR_EYES]}"
  '
  assert_success
  assert_output_contains "MAIL_MODE=smtp MAIL_HOST=smtp.example.org FOUR_EYES=true"
  assert_output_contains "project names unset: unset unset"
  assert_output_contains "previous: smtp true"
}

@test "a role nobody linked exists in code with the module's proposal" {
  mail_schema
  wz_loaded 'echo "MAIL_PORT=$MAIL_PORT MAIL_TLS=[$MAIL_TLS]"'
  assert_success
  assert_equal "$output" "MAIL_PORT=587 MAIL_TLS=[]"
}

@test "list, example and .env carry only the project's names and the role's standard values" {
  mail_schema
  run ./env.sh example
  assert_success
  wz_loaded '
    MAIL_MODE=oauth2
    MAIL_HOST=smtp.example.org
    MAIL_PASSWORD=pw
    MAIL_PORT=2525
    MAIL_TLS=tls
    FOUR_EYES=true
    _wizard_secrets_fill
    _wizard_envfile_write
  '
  assert_success
  run cat .env
  assert_output_contains "SMTP_AUTH_METHOD='oauth2'"
  assert_output_contains "SMTP_HOST='smtp.example.org'"
  assert_output_contains "SMTP_PASS='pw'"
  assert_output_contains "FOUR_EYES='1'"
  run grep -c "MAIL_" .env .env.example
  assert_equal "$output" $'.env:0\n.env.example:0'

  run ./env.sh list
  assert_success
  assert_output_contains "SMTP_AUTH_METHOD  MAIL_MODE"
  assert_output_contains "Papeles sin enlazar"
  assert_output_contains "MAIL_PORT"
  assert_output_contains "MAIL_TLS"
  run cat .env.example
  assert_output_contains "# Valores: none, smtp, relay, oauth2"
  assert_output_contains "SMTP_AUTH_METHOD=none"
}

@test "a role that is not linked appears in no file" {
  mail_schema
  ./env.sh example
  wz_loaded 'MAIL_PORT=2525; MAIL_TLS=tls; MAIL_PASSWORD=pw; _wizard_secrets_fill; _wizard_envfile_write'
  assert_success
  run grep -E "MAIL_PORT|MAIL_TLS|2525" .env .env.example
  assert_failure 1
}

@test "the generator of a role is only a proposal: the project decides" {
  schema <<'SCHEMA'
# @role=MAIL_MODE
MODE=none
# @role=MAIL_PANEL_PASSWORD
PANEL=
SCHEMA
  wz '_wizard_schema_require; echo "[${_WIZARD_ATTR[var.PANEL.generate]}] ${_WIZARD_ATTR[var.PANEL.sensitive]}"'
  assert_success
  assert_equal "$output" "[] 1"
}

@test "a step without a role file declares no roles" {
  STEPS="mail four-eyes vars"
  setup_project
  mail_schema
  run ./env.sh list
  assert_success
}

@test "a role file in setup/ takes precedence over the module of the same name" {
  mkdir -p lib-copy
  cp -r "$WIZARD_LIB/." lib-copy/
  mkdir -p lib-copy/modules
  printf '# @required\nSHIPPED_ROLE=\n' > lib-copy/modules/mail.roles
  export WIZARD_LIB="$PWD/lib-copy"
  mail_schema
  wz '_wizard_schema_require; echo "${_WIZARD_ROLES[*]}"'
  assert_success
  assert_output_contains "MAIL_MODE"
  refute_output_contains "SHIPPED_ROLE"
  rm setup/mail.roles
  wz '_wizard_schema_load || true; echo "${_WIZARD_ROLES[*]}"'
  assert_equal "$output" "SHIPPED_ROLE"
}

# --- @role errors -----------------------------------------------------------

@test "error: the role does not exist in any listed module" {
  assert_schema_error 2 "X: el papel «MAIL_MODO» no existe en ningún módulo de la lista de pasos" <<'SCHEMA'
# @role=MAIL_MODO
X=
# @role=MAIL_MODE
MODE=none
SCHEMA
}

@test "error: a role of a module that is not in the list of steps" {
  STEPS="vars"
  setup_project
  assert_schema_error 2 "el papel «MAIL_MODE» no existe" <<'SCHEMA'
# @role=MAIL_MODE
MODE=none
SCHEMA
}

@test "error: two variables with the same role" {
  assert_schema_error 4 "B: el papel MAIL_MODE ya está enlazado a A (línea 2)" <<'SCHEMA'
# @role=MAIL_MODE
A=none
# @role=MAIL_MODE
B=none
SCHEMA
}

@test "error: an own variable named like a role without being linked to it" {
  assert_schema_error 3 "MAIL_HOST se llama igual que el papel MAIL_HOST del módulo mail" <<'SCHEMA'
# @role=MAIL_MODE
MODE=none
MAIL_HOST=smtp.example.org
SCHEMA
}

@test "error: a variable named like a role but linked to another one" {
  assert_schema_error 4 "MAIL_HOST se llama igual que el papel MAIL_HOST" <<'SCHEMA'
# @role=MAIL_MODE
MODE=none
# @role=MAIL_PORT
MAIL_HOST=25
SCHEMA
}

@test "a variable may carry the name of the role it is linked to" {
  schema <<'SCHEMA'
# @role=MAIL_MODE
MAIL_MODE=none
SCHEMA
  run ./env.sh list
  assert_success
}

@test "error: a required role is not linked" {
  schema <<'SCHEMA'
# @role=MAIL_HOST
SMTP_HOST=
SCHEMA
  run ./env.sh list
  assert_failure 1
  assert_output_contains ".env.schema: falta enlazar el papel obligatorio MAIL_MODE del módulo mail"
}

@test "error: decorators that the role already fixes" {
  local decorator
  for decorator in "@type=string" "@sensitive" "@ask" "@computed" "@values(none=0, smtp=1, relay=2, oauth2=3)"; do
    printf '# @role=MAIL_MODE %s\nMODE=\n' "$decorator" > .env.schema
    run ./env.sh list
    assert_failure 1
    assert_output_contains ".env.schema:2: MODE: @${decorator:1:3}"
    assert_output_contains "no se admite junto a @role"
  done
}

@test "@generate, @regenerate, @required, @optional and @example are admitted next to @role" {
  schema <<'SCHEMA'
# @role=MAIL_MODE @optional
MODE=none
# @role=MAIL_HOST @required @example=smtp.example.org
HOST=
# @role=MAIL_PASSWORD @generate=hex(8) @regenerate=never
PASS=
SCHEMA
  run ./env.sh list
  assert_success
}

@test "error: @generate on a role that is not a secret" {
  assert_schema_error 4 "HOST: @generate exige @sensitive" <<'SCHEMA'
# @role=MAIL_MODE
MODE=none
# @role=MAIL_HOST @generate=hex(8)
HOST=
SCHEMA
}

@test "error: the default of a linked variable must be a standard value of the role" {
  assert_schema_error 2 "MODE: el valor por defecto no cumple su tipo: debe ser uno de: none, smtp, relay, oauth2" <<'SCHEMA'
# @role=MAIL_MODE
MODE=PLAIN
SCHEMA
}

@test "error: role files are checked too, with their own file:line" {
  roles bad <<'ROLES'
# @ask
ROLE_A=

# @type=port
ROLE_B=http

# @generate=hex(8)
ROLE_C=

ROLE_A=again

MAIL_MODE=
ROLES
  STEPS="mail bad vars"
  setup_project
  schema <<'SCHEMA'
# @role=MAIL_MODE
MODE=none
SCHEMA
  run ./env.sh list
  assert_failure 1
  assert_output_contains "setup/bad.roles:1: @ask no se admite en un fichero de papeles"
  assert_output_contains "setup/bad.roles:5: ROLE_B: el valor por defecto no cumple su tipo"
  assert_output_contains "setup/bad.roles:8: ROLE_C: @generate exige @sensitive"
  assert_output_contains "setup/bad.roles:10: el papel ROLE_A ya está definido en setup/bad.roles:2"
  assert_output_contains "setup/bad.roles:12: el papel MAIL_MODE ya está definido en setup/mail.roles:4"
}

@test "error: a role file has no header" {
  roles bad <<'ROLES'
# Papeles
# ---
ROLE_A=
ROLES
  STEPS="bad vars"
  setup_project
  schema <<'SCHEMA'
A=1
SCHEMA
  run ./env.sh list
  assert_failure 1
  assert_output_contains "setup/bad.roles:2: el divisor"
}

# --- @values ----------------------------------------------------------------

# A project without modules: nothing to link.
plain_project() {
  STEPS="vars"
  setup_project
}


@test "@values: the file keeps the project's value and code sees the canonical one" {
  plain_project
  schema <<'SCHEMA'
# @ask @type=boolean @values(true=1, false=0)
FOUR_EYES=0

# @type=enum(local, cloud) @values(local=ollama, cloud="cloud-run")
MODEL_HOST=ollama

# @type=boolean @values(true=si, false="")
LEGACY=
SCHEMA
  wz_loaded '
    echo "defaults: $FOUR_EYES $MODEL_HOST $LEGACY"
    FOUR_EYES=true
    MODEL_HOST=cloud
    LEGACY=true
    _wizard_envfile_write
  '
  assert_success
  assert_output_contains "defaults: false local false"
  run cat .env
  assert_output_contains "FOUR_EYES='1'"
  assert_output_contains "MODEL_HOST='cloud-run'"
  assert_output_contains "LEGACY='si'"
  refute_output_contains "true"

  wz_loaded 'echo "reloaded: $FOUR_EYES $MODEL_HOST $LEGACY"; LEGACY=false; _wizard_envfile_write'
  assert_success
  assert_output_contains "reloaded: true cloud true"
  run grep "^LEGACY=" .env
  assert_equal "$output" "LEGACY=''"
  wz_loaded 'echo "empty means: $LEGACY"'
  assert_equal "$output" "empty means: false"
}

@test "@values: a stored value the mapping does not know is loaded as it is and fails validation" {
  plain_project
  schema <<'SCHEMA'
# @type=boolean @values(true=1, false=0)
FOUR_EYES=0
SCHEMA
  printf "FOUR_EYES='yes'\n" > .env
  wz_loaded '
    echo "loaded: $FOUR_EYES"
    _wizard_schema_check_value FOUR_EYES "$FOUR_EYES" || echo "invalid: $REPLY"
  '
  assert_success
  assert_output_contains "loaded: yes"
  assert_output_contains "invalid: debe ser true o false"
}

@test "@values: writing a value the mapping cannot store fails and changes nothing" {
  plain_project
  schema <<'SCHEMA'
# @type=boolean @values(true=1, false=0)
FOUR_EYES=0
SCHEMA
  printf "FOUR_EYES='1'\n" > .env
  wz_loaded 'FOUR_EYES=maybe; _wizard_envfile_write'
  assert_failure 1
  assert_output_contains "FOUR_EYES tiene un valor que su @values no sabe guardar"
  refute_output_contains maybe
  assert_equal "$(cat .env)" "FOUR_EYES='1'"
}

@test "error: @values next to @role" {
  assert_schema_error 2 "MODE: @values no se admite junto a @role" <<'SCHEMA'
# @role=MAIL_MODE @values(none=0, smtp=1, relay=2, oauth2=3)
MODE=
SCHEMA
}

@test "error: @values whose mapping is not one to one" {
  plain_project
  assert_schema_error 2 "dos valores se guardan igual («1»); la correspondencia debe ser uno a uno" <<'SCHEMA'
# @type=boolean @values(true=1, false=1)
A=1
SCHEMA
}

@test "error: @values must list every value" {
  plain_project
  assert_schema_error 2 "@values debe dar un valor guardado a todos los valores; faltan: c" <<'SCHEMA'
# @type=enum(a, b, c) @values(a=1, b=2)
A=1
SCHEMA
  assert_schema_error 2 "faltan: false" <<'SCHEMA'
# @type=boolean @values(true=1)
A=1
SCHEMA
}

@test "error: @values with a value the type does not have" {
  plain_project
  assert_schema_error 2 "@values: «maybe» no es un valor del tipo" <<'SCHEMA'
# @type=boolean @values(true=1, false=0, maybe=2)
A=1
SCHEMA
}

@test "error: @values with a repeated value" {
  plain_project
  assert_schema_error 2 "@values: «true» está repetido" <<'SCHEMA'
# @type=boolean @values(true=1, true=2, false=0)
A=1
SCHEMA
}

@test "error: @values only applies to boolean and enum" {
  plain_project
  assert_schema_error 2 "@values solo se admite en variables boolean o enum" <<'SCHEMA'
# @type=port @values(80=http)
A=
SCHEMA
  assert_schema_error 2 "@values solo se admite en variables boolean o enum" <<'SCHEMA'
# @values(a=1)
A=
SCHEMA
}

@test "error: malformed @values" {
  plain_project
  assert_schema_error 2 "@values se escribe valor=guardado" <<'SCHEMA'
# @type=boolean @values(true, false)
A=
SCHEMA
  assert_schema_error 2 "está mal escrito" <<'SCHEMA'
# @type=boolean @values(true=, false=0)
A=
SCHEMA
}

@test "error: the default must be one of the stored values" {
  plain_project
  assert_schema_error 2 "A: el valor por defecto no es ninguno de los que guarda @values" <<'SCHEMA'
# @type=boolean @values(true=1, false=0)
A=true
SCHEMA
}
