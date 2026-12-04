#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# ./env.sh check without steps: schema, .env.example and .env (A11, 1-3).

load test_helper

setup() {
  STEPS="vars"
  setup_project
  schema <<'SCHEMA'
# --- Aplicación ---
# @type=enum(DEBUG, INFO)
LOG_LEVEL=INFO

# @required
ORG_NAME=

# @type=number(min=5, max=480)
SESSION_MINUTES=60

# @sensitive @generate=hex(16)
JWT_SECRET=

# @sensitive @type=number
PIN=

# @type=boolean @values(true=1, false=0)
FOUR_EYES=0

OPTIONAL=
SCHEMA
  ./env.sh example > /dev/null
}

good_env() {
  cat > .env <<'ENV'
LOG_LEVEL='DEBUG'
ORG_NAME='Ayuntamiento'
SESSION_MINUTES='30'
JWT_SECRET='0123456789abcdef0123456789abcdef'
PIN='1234'
FOUR_EYES='1'
OPTIONAL=''
ENV
  chmod 600 .env
}

# A checksum of everything in the project, to prove that nothing changed.
snapshot() { find . -type f -exec sha256sum {} + | sort -k 2; find . -printf '%p %m\n' | sort; }

@test "check: schema and example alone are fine before the first installation" {
  run ./env.sh check
  assert_success
  assert_output_contains "Todo correcto"
  assert_output_contains "todavía no hay .env"
}

@test "check: a correct .env passes" {
  good_env
  run ./env.sh check
  assert_success
  assert_output_contains "Todo correcto: .env.schema, .env.example y .env."
}

@test "check: changes nothing, even when it fails" {
  good_env
  local before
  before="$(snapshot)"
  ./env.sh check
  assert_equal "$(snapshot)" "$before"
  sed -i "s/^PIN=.*/PIN='abc'/; /^OPTIONAL=/d" .env
  echo "stale" >> .env.example
  before="$(snapshot)"
  run ./env.sh check
  assert_failure 1
  assert_equal "$(snapshot)" "$before"
}

@test "check: schema errors are listed with file:line" {
  printf '# @type=port\nA=http\n# @nope\nB=\n' > .env.schema
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env.schema:2: A: el valor por defecto no cumple su tipo"
  assert_output_contains ".env.schema:3: decorador desconocido: @nope"
  assert_output_contains "check: 2 problema(s)"
}

@test "check: a missing .env.example fails" {
  rm .env.example
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env.example: no existe; se genera con ./env.sh example"
}

@test "check: a .env.example that differs from the generated one fails" {
  echo "# hand edit" >> .env.example
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env.example: no coincide con .env.schema"
  # Changing the schema without regenerating is the usual way to get here.
  ./env.sh example > /dev/null
  printf '\nNEW_VARIABLE=1\n' >> .env.schema
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env.example: no coincide con .env.schema"
}

@test "check: a key of the schema missing from the .env fails" {
  good_env
  sed -i '/^OPTIONAL=/d' .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: falta OPTIONAL"
}

@test "check: a value that does not match its type fails" {
  good_env
  sed -i "s/^LOG_LEVEL=.*/LOG_LEVEL='TRACE'/; s/^SESSION_MINUTES=.*/SESSION_MINUTES='900'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: LOG_LEVEL debe ser uno de: DEBUG, INFO"
  assert_output_contains ".env: SESSION_MINUTES debe ser menor o igual que 480"
  assert_output_contains "check: 2 problema(s)"
}

@test "check: a stored value outside @values fails" {
  good_env
  sed -i "s/^FOUR_EYES=.*/FOUR_EYES='true'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: FOUR_EYES no es ninguno de los valores que admite el esquema"
}

@test "check: an empty required variable fails" {
  good_env
  sed -i "s/^ORG_NAME=.*/ORG_NAME=''/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: ORG_NAME es obligatoria y está vacía"
}

@test "check: an empty generated secret fails" {
  good_env
  sed -i "s/^JWT_SECRET=.*/JWT_SECRET=/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: JWT_SECRET es un secreto generado y está vacío"
}

@test "check: an empty optional value is fine for any type" {
  good_env
  sed -i "s/^PIN=.*/PIN=''/; s/^SESSION_MINUTES=.*/SESSION_MINUTES=/; s/^FOUR_EYES=.*/FOUR_EYES=''/" .env
  run ./env.sh check
  assert_success
}

@test "check: badly quoted values fail" {
  good_env
  sed -i "s/^ORG_NAME=.*/ORG_NAME='sin cerrar/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: ORG_NAME tiene las comillas mal puestas"
}

@test "check: never shows the value of a variable" {
  good_env
  sed -i "s/^PIN=.*/PIN='S3cr3t-Zx9'/; s/^JWT_SECRET=.*/JWT_SECRET='it'\"'\"'s-Zx9-secret'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: PIN debe ser un número entero"
  assert_output_contains ".env: JWT_SECRET"
  refute_output_contains "Zx9"
}

@test "check: other permissions than WIZARD_ENV_MODE only warn" {
  good_env
  chmod 644 .env
  run ./env.sh check
  assert_success
  assert_output_contains ".env: permisos 644; deberían ser 600"
  export WIZARD_ENV_MODE=0644
  run ./env.sh check
  assert_success
  refute_output_contains "permisos"
}

@test "check: keys the schema does not know are not a problem" {
  good_env
  echo "HAND_ADDED=1" >> .env
  run ./env.sh check
  assert_success
}

@test "check: every problem is listed before failing" {
  good_env
  sed -i "s/^LOG_LEVEL=.*/LOG_LEVEL='TRACE'/; s/^ORG_NAME=.*/ORG_NAME=/; /^OPTIONAL=/d; s/^JWT_SECRET=.*/JWT_SECRET=''/" .env
  rm .env.example
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env.example: no existe"
  assert_output_contains ".env: LOG_LEVEL"
  assert_output_contains ".env: ORG_NAME"
  assert_output_contains ".env: JWT_SECRET"
  assert_output_contains ".env: falta OPTIONAL"
  assert_output_contains "check: 5 problema(s). No se ha cambiado nada."
}

@test "check: with roles, the .env is validated against the role's standard values" {
  STEPS="mail vars"
  setup_project
  roles mail <<'ROLES'
# @required @type=enum(none, smtp)
MAIL_MODE=none
# @type=port
MAIL_PORT=
ROLES
  schema <<'SCHEMA'
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none
# @role=MAIL_PORT
SMTP_PORT=
SCHEMA
  ./env.sh example > /dev/null
  printf "SMTP_AUTH_METHOD='PLAIN'\nSMTP_PORT='70000'\n" > .env
  chmod 600 .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains ".env: SMTP_AUTH_METHOD debe ser uno de: none, smtp"
  assert_output_contains ".env: SMTP_PORT debe ser un puerto entre 1 y 65535"
  refute_output_contains "MAIL_"
  printf "SMTP_AUTH_METHOD='smtp'\nSMTP_PORT='587'\n" > .env
  run ./env.sh check
  assert_success
}

@test "check: warns about schema variables exported in the environment, and passes" {
  good_env
  LOG_LEVEL=TRACE OPTIONAL=x run ./env.sh check
  assert_success
  assert_output_contains "LOG_LEVEL está exportada en tu entorno"
  assert_output_contains "OPTIONAL está exportada en tu entorno"
  assert_output_contains "env -u LOG_LEVEL ./env.sh"
  refute_output_contains "TRACE"
  refute_output_contains "ORG_NAME está exportada"
  run ./env.sh check
  refute_output_contains "exportada"
}

@test "check: for a linked variable, the name that matters is the role" {
  STEPS="mail vars"
  setup_project
  roles mail <<'ROLES'
# @required @type=enum(none, smtp)
MAIL_MODE=none
MAIL_HOST=
ROLES
  schema <<'SCHEMA'
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none
SCHEMA
  ./env.sh example > /dev/null
  SMTP_AUTH_METHOD=x run ./env.sh check
  assert_success
  refute_output_contains "exportada"
  MAIL_MODE=x MAIL_HOST=y run ./env.sh check
  assert_success
  assert_output_contains "MAIL_MODE está exportada en tu entorno"
  assert_output_contains "MAIL_HOST está exportada en tu entorno"
}

# --- Steps in check ---------------------------------------------------------------------

# A project with two steps that have something to say.
project_with_steps() {
  STEPS="first vars second"
  setup_project
  printf 'A=1\n' > .env.schema
  ./env.sh example > /dev/null
}

@test "check: runs the preflight of every step and lists each one that fails" {
  project_with_steps
  step first <<'STEP'
first_preflight() { wizard_fail "Falta el grupo «certs»."; }
STEP
  step second <<'STEP'
second_preflight() { wizard_error "Docker demasiado antiguo."; return 1; }
STEP
  run ./env.sh check
  assert_failure 1
  assert_output_contains "Falta el grupo «certs»."
  assert_output_contains "El paso «first» no encuentra en este equipo lo que necesita."
  assert_output_contains "Docker demasiado antiguo."
  assert_output_contains "El paso «second» no encuentra en este equipo lo que necesita."
  assert_output_contains "check: 2 problema(s)"
}

@test "check: runs the check of every step, with the .env loaded" {
  project_with_steps
  step first <<'STEP'
first_check() { [[ $A == 2 ]] || { wizard_error "A debería valer 2."; return 1; }; }
STEP
  step second <<'STEP'
second_check() { echo "second sees A=$A"; }
STEP
  printf "A='1'\n" > .env
  chmod 600 .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "A debería valer 2."
  assert_output_contains "La comprobación del paso «first» ha fallado."
  assert_output_contains "second sees A=1"
  assert_output_contains "check: 1 problema(s)"
  printf "A='2'\n" > .env
  run ./env.sh check
  assert_success
}

@test "check: before the first installation the steps have nothing to check" {
  project_with_steps
  step first <<'STEP'
first_check() { echo "should not run"; return 1; }
STEP
  run ./env.sh check
  assert_success
  refute_output_contains "should not run"
}

@test "check: a step cannot change anything through the API meant for applying" {
  project_with_steps
  step first <<'STEP'
first_check() { echo x > src.txt; wizard_install_file src.txt out.txt; }
STEP
  printf "A='1'\n" > .env
  chmod 600 .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "wizard_install_file solo se puede usar al aplicar o al renovar"
  [[ ! -e out.txt ]]
}
