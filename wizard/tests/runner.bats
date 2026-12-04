#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/runner: the cycle of a run (A7) and the options of A9.

load test_helper

setup() {
  STEPS="mail vars extra"
  setup_project
  roles mail <<'ROLES'
# Método de envío
# @required @type=enum(none, smtp)
MAIL_MODE=none
# Servidor de correo
MAIL_HOST=
ROLES
  step mail <<'STEP'
wizard_step_title "Correo saliente"
mail_ask() {
  wizard_ask MAIL_MODE
  if [[ $MAIL_MODE == smtp ]]; then wizard_ask MAIL_HOST --required; else wizard_clear MAIL_HOST; fi
}
mail_summary() { wizard_summary_line "Correo" "$MAIL_MODE${MAIL_HOST:+ · $MAIL_HOST}"; }
mail_apply() { echo "applied mail" >> applied.log; }
mail_check() { echo "checked mail"; }
STEP
  step extra <<'STEP'
wizard_step_title "Extra"
extra_summary() { wizard_summary_line "Extra" "resumen de extra"; }
extra_apply() { echo "applied extra" >> applied.log; }
extra_check() { echo "checked extra"; }
STEP
  schema <<'SCHEMA'
# --- Aplicación ---
# Nivel de registro
# @ask @type=enum(A, B, C)
LEVEL=A

# Minutos de sesión
# @ask @type=number(min=5, max=480)
MINUTES=60

# @required
ORG=Ayuntamiento

# --- Correo ---
# @role=MAIL_MODE
SMTP_AUTH_METHOD=none
# @role=MAIL_HOST
SMTP_HOST=

# --- Claves ---
# Clave de sesiones
# @sensitive @generate=hex(16)
SESSION_KEY=
# Clave de la base de datos
# @sensitive @generate=password(20) @regenerate=never
DB_PASSWORD=
# Clave de la API
# @sensitive @generate=urlsafe(24)
API_KEY=
SCHEMA
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }
snapshot() { find . -type f ! -name applied.log -exec sha256sum {} + | sort -k 2; }

# --- Two phases -----------------------------------------------------------------------

@test "nothing is written before the summary is confirmed" {
  type_answers "2" "smtp.example.org" "B" "30" "n"
  assert_success
  assert_output_contains "--- Resumen ---"
  assert_output_contains "  Correo:           smtp · smtp.example.org"
  assert_output_contains "🔹 ¿Guardar? (S/n): "
  assert_output_contains "No se ha cambiado nada."
  [[ ! -e .env && ! -e applied.log ]]
  refute_output_contains "checked"
  assert_equal "$(find . -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | tr '\n' ' ')" ".env.schema env.sh setup "
}

@test "answering no to «¿Guardar?» leaves an existing installation untouched" {
  ./env.sh --yes > /dev/null
  rm applied.log
  local before
  before="$(snapshot)"
  type_answers "2" "smtp.example.org" "C" "30" "n" "n"
  assert_success
  assert_output_contains "No se ha cambiado nada."
  assert_equal "$(snapshot)" "$before"
  [[ ! -e applied.log ]]
}

@test "confirming applies the steps in order, writes the .env and runs the checks" {
  type_answers "2" "smtp.example.org" "B" "30" ""
  assert_success
  assert_equal "$(cat applied.log)" "applied mail
applied extra"
  assert_output_contains ".env guardado."
  assert_output_contains "checked mail"
  assert_output_contains "checked extra"
  assert_equal "$(value_of LEVEL)" B
  assert_equal "$(value_of MINUTES)" 30
  assert_equal "$(value_of SMTP_AUTH_METHOD)" smtp
  assert_equal "$(value_of SMTP_HOST)" smtp.example.org
  assert_equal "$(stat -c %a .env)" 600
}

@test "the steps are numbered and only those with questions get a heading" {
  type_answers "" "" "" "n"
  assert_output_contains "--- 1. Correo saliente ---"
  assert_output_contains "--- 2. Datos de la aplicación ---"
  refute_output_contains ". Extra ---"
}

@test "the summary counts the secrets: kept and new" {
  run ./env.sh --yes
  assert_output_contains "  Secretos:         0 conservados, 3 nuevos"
  run ./env.sh --yes
  assert_output_contains "  Secretos:         3 conservados, 0 nuevos"
}

@test "the final notice names the generated secrets and never shows a value" {
  sed -i 's/^wizard_run/wizard_next_step "make up"\nwizard_run/' env.sh
  run ./env.sh --yes
  assert_success
  assert_output_contains "Los secretos generados no se muestran por pantalla. Consúltalos en .env:"
  [[ "$output" =~ SESSION_KEY\ +Clave\ de\ sesiones ]]
  [[ "$output" =~ DB_PASSWORD\ +Clave\ de\ la\ base\ de\ datos ]]
  assert_output_contains " Siguiente paso: make up"
  local key
  for key in SESSION_KEY DB_PASSWORD API_KEY; do
    refute_output_contains "$(value_of "$key")"
  done
  # Nothing new the second time: the notice does not list secrets.
  run ./env.sh --yes
  refute_output_contains "Los secretos generados"
}

@test "repeating a run without changing answers changes no value" {
  ./env.sh --yes > /dev/null
  local first
  first="$(env_body)"
  ./env.sh --yes > /dev/null
  type_answers "" "" "" "" "" > /dev/null
  assert_equal "$(env_body)" "$first"
}

# --- Without questions ----------------------------------------------------------------

@test "--yes: no questions; current values or defaults; the confirmation is taken as given" {
  run ./env.sh --yes
  assert_success
  refute_output_contains "🔹"
  assert_equal "$(value_of LEVEL)" A
  printf "LEVEL='C'\nMINUTES='15'\n" > .env
  run ./env.sh --yes
  assert_success
  assert_equal "$(value_of LEVEL)" C
  assert_equal "$(value_of MINUTES)" 15
  assert_equal "$(value_of ORG)" Ayuntamiento
}

@test "--answers: values come from the file, with the project's names" {
  cat > answers.env <<'ANSWERS'
# comentario
LEVEL=B
MINUTES='45'
SMTP_AUTH_METHOD=smtp
SMTP_HOST="smtp.example.org"
IGNORED_KEY=whatever
ANSWERS
  run ./env.sh --answers answers.env
  assert_success
  refute_output_contains "🔹"
  assert_equal "$(value_of LEVEL)" B
  assert_equal "$(value_of MINUTES)" 45
  assert_equal "$(value_of SMTP_AUTH_METHOD)" smtp
  assert_equal "$(value_of SMTP_HOST)" smtp.example.org
  refute_output_contains "IGNORED_KEY"
  run grep -c IGNORED_KEY .env
  assert_equal "$output" 0
}

@test "--answers: what the file does not say keeps its current value" {
  printf "LEVEL='C'\nMINUTES='15'\n" > .env
  echo "MINUTES=20" > answers.env
  run ./env.sh --answers=answers.env
  assert_success
  assert_equal "$(value_of LEVEL)" C
  assert_equal "$(value_of MINUTES)" 20
}

@test "--answers: another .env is a valid answers file" {
  ./env.sh --yes > /dev/null
  sed -i "s/^LEVEL=.*/LEVEL='C'/" .env
  mv .env other.env
  rm -f .env.bak.*
  run ./env.sh --yes --answers other.env
  assert_success
  assert_equal "$(value_of LEVEL)" C
}

@test "--answers: every validation error is listed before failing, and nothing changes" {
  cat > answers.env <<'ANSWERS'
LEVEL=D
MINUTES=1000
SMTP_AUTH_METHOD=smtp
ANSWERS
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "LEVEL debe ser uno de: A, B, C"
  assert_output_contains "MINUTES debe ser menor o igual que 480"
  assert_output_contains "SMTP_HOST es obligatoria y no tiene valor"
  assert_output_contains "Hay valores que no valen. No se ha cambiado nada."
  [[ ! -e .env && ! -e applied.log ]]
}

@test "--answers: a missing or malformed file is an error" {
  run ./env.sh --answers no-such-file
  assert_failure 2
  assert_output_contains "No existe o no se puede leer el fichero de respuestas"
  run ./env.sh --answers
  assert_failure 2
  assert_output_contains "--answers necesita un fichero"
  echo "LEVEL='B" > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "answers.env:1: LEVEL: comillas sin cerrar"
  [[ ! -e .env ]]
}

@test "wizard_prompt and wizard_confirm read their keys from the answers file" {
  step extra <<'STEP'
extra_ask() {
  wizard_prompt extra_tenant "Tenant" --required
  wizard_prompt extra_port "Puerto" --type port --default 25
  wizard_confirm "¿Entorno de pruebas?" n EXTRA_STAGING && extra_staging=sí || extra_staging=no
  wizard_confirm "¿Otra cosa?" s && extra_other=sí || extra_other=no
}
extra_summary() { wizard_summary_line "Extra" "$extra_tenant $extra_port $extra_staging $extra_other"; }
STEP
  printf 'extra_tenant=contoso\nEXTRA_STAGING=s\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "  Extra:            contoso 25 sí sí"
  printf 'extra_port=http\nEXTRA_STAGING=quizá\n' > answers.env
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "extra_tenant es obligatoria y no está en el fichero de respuestas"
  assert_output_contains "extra_port debe ser un puerto"
  assert_output_contains "EXTRA_STAGING debe ser s o n"
}

@test "without a terminal and without --yes or --answers the assistant explains and stops" {
  run bash -c './env.sh < /dev/null'
  assert_failure 2
  assert_output_contains "La entrada no es un terminal"
  assert_output_contains "--yes"
  assert_output_contains "--answers"
  [[ ! -e .env ]]
}

@test "--dry-run: reaches the summary and applies nothing" {
  run ./env.sh --yes --dry-run
  assert_success
  assert_output_contains "--- Resumen ---"
  assert_output_contains "Simulación (--dry-run): no se ha cambiado nada."
  [[ ! -e .env && ! -e applied.log ]]
  type_answers "2" "smtp.example.org" "B" "30" -- --dry-run
  assert_success
  assert_output_contains "  Correo:           smtp · smtp.example.org"
  refute_output_contains "¿Guardar?"
  [[ ! -e .env && ! -e applied.log ]]
}

# --- Partial runs -----------------------------------------------------------------------

@test "partial: only the requested steps ask, summarize and apply; every check runs" {
  ./env.sh --yes > /dev/null
  rm applied.log
  type_answers "1" "" -- mail
  assert_success
  assert_output_contains "Test Project · configuración"
  assert_output_contains "--- 1. Correo saliente ---"
  refute_output_contains "Nivel de registro"
  refute_output_contains "resumen de extra"
  assert_output_contains "checked mail"
  assert_output_contains "checked extra"
  assert_equal "$(tail -n 1 applied.log)" "applied mail"
}

@test "partial: the whole .env is rewritten and everything else is kept" {
  printf "LEVEL='C'\nMINUTES='15'\nORG='Otro'\nHAND_ADDED=1\nSESSION_KEY='0123456789abcdef0123456789abcdef'\n" > .env
  type_answers "2" "smtp.example.org" "" -- mail
  assert_success
  assert_equal "$(value_of LEVEL)" C
  assert_equal "$(value_of MINUTES)" 15
  assert_equal "$(value_of ORG)" Otro
  assert_equal "$(value_of SESSION_KEY)" 0123456789abcdef0123456789abcdef
  assert_equal "$(value_of SMTP_HOST)" smtp.example.org
  grep -q '^HAND_ADDED=1$' .env
  # Missing secrets are generated without asking about the existing ones.
  [[ -n "$(value_of DB_PASSWORD)" && -n "$(value_of API_KEY)" ]]
  refute_output_contains "¿Regenerar?"
}

@test "partial: several steps run in the order of wizard_steps; unknown names are a usage error" {
  run ./env.sh --yes extra mail
  assert_success
  assert_equal "$(cat applied.log)" "applied mail
applied extra"
  run ./env.sh --yes mail nonsense
  assert_failure 2
  assert_output_contains "Orden o paso desconocido: nonsense"
}

# --- Secrets ----------------------------------------------------------------------------

@test "a complete interactive run offers to regenerate, listing names; the default keeps them" {
  ./env.sh --yes > /dev/null
  local session db api
  session="$(value_of SESSION_KEY)"
  db="$(value_of DB_PASSWORD)"
  api="$(value_of API_KEY)"
  type_answers "" "" "" "" ""
  assert_success
  [[ "$output" =~ SESSION_KEY\ +Clave\ de\ sesiones ]]
  [[ "$output" =~ API_KEY\ +Clave\ de\ la\ API ]]
  # @regenerate=never is not even offered.
  [[ ! "${output%%--- Resumen*}" =~ DB_PASSWORD ]]
  assert_output_contains "🔹 ¿Regenerar? (s/N): "
  assert_equal "$(value_of SESSION_KEY)" "$session"
  assert_equal "$(value_of DB_PASSWORD)" "$db"
  assert_equal "$(value_of API_KEY)" "$api"
  refute_output_contains "$session"
}

@test "answering yes regenerates every secret except the @regenerate=never ones" {
  ./env.sh --yes > /dev/null
  local session db api
  session="$(value_of SESSION_KEY)"
  db="$(value_of DB_PASSWORD)"
  api="$(value_of API_KEY)"
  type_answers "" "" "" "s" ""
  assert_success
  assert_output_contains "  Secretos:         1 conservados, 2 nuevos"
  [[ "$(value_of SESSION_KEY)" != "$session" && "$(value_of SESSION_KEY)" =~ ^[0-9a-f]{32}$ ]]
  [[ "$(value_of API_KEY)" != "$api" ]]
  assert_equal "$(value_of DB_PASSWORD)" "$db"
}

@test "--regenerate regenerates all the allowed secrets, also without questions" {
  ./env.sh --yes > /dev/null
  local session db
  session="$(value_of SESSION_KEY)"
  db="$(value_of DB_PASSWORD)"
  run ./env.sh --yes --regenerate
  assert_success
  [[ "$(value_of SESSION_KEY)" != "$session" ]]
  assert_equal "$(value_of DB_PASSWORD)" "$db"
}

@test "--regenerate=VAR regenerates only the named ones" {
  ./env.sh --yes > /dev/null
  local session api
  session="$(value_of SESSION_KEY)"
  api="$(value_of API_KEY)"
  type_answers "" "" "" "" -- --regenerate=API_KEY
  assert_success
  refute_output_contains "¿Regenerar?"
  assert_equal "$(value_of SESSION_KEY)" "$session"
  [[ "$(value_of API_KEY)" != "$api" ]]
}

@test "--regenerate with a @regenerate=never or unknown variable fails before asking anything" {
  ./env.sh --yes > /dev/null
  local before
  before="$(snapshot)"
  type_answers "" "" "" "" -- --regenerate=DB_PASSWORD
  assert_failure 2
  assert_output_contains "--regenerate: DB_PASSWORD está marcada @regenerate=never"
  refute_output_contains "🔹"
  run ./env.sh --yes --regenerate=LEVEL,API_KEY
  assert_failure 2
  assert_output_contains "--regenerate: «LEVEL» no es una variable generada del esquema"
  run ./env.sh --yes --regenerate=
  assert_failure 2
  assert_equal "$(snapshot)" "$before"
}

@test "wizard_was_regenerated tells a step that a secret was replaced" {
  step extra <<'STEP'
extra_apply() {
  wizard_was_regenerated SESSION_KEY && echo "session replaced" || echo "session same"
  wizard_was_regenerated DB_PASSWORD && echo "db replaced" || echo "db same"
}
STEP
  run ./env.sh --yes
  assert_output_contains "session same"
  run ./env.sh --yes --regenerate
  assert_output_contains "session replaced"
  assert_output_contains "db same"
}

# --- Validation and failures ------------------------------------------------------------

@test "a value of the .env that is not valid stops the run, by name, before anything changes" {
  printf "LEVEL='A'\nORG=''\nMINUTES='S3cr3t-Zx9'\n" > .env
  local before
  before="$(snapshot)"
  run ./env.sh --yes mail
  assert_failure 1
  assert_output_contains "MINUTES debe ser un número entero"
  assert_output_contains "ORG es obligatoria y está vacía"
  assert_output_contains "No se ha cambiado nada."
  refute_output_contains "Zx9"
  assert_equal "$(snapshot)" "$before"
  [[ ! -e applied.log ]]
}

@test "a @computed variable may be filled while applying; if it is required and stays empty the .env is not written" {
  cat >> .env.schema <<'SCHEMA'
# @computed @required
GID=
SCHEMA
  step extra <<'STEP'
extra_apply() { wizard_set GID 1234; }
STEP
  run ./env.sh --yes
  assert_success
  assert_equal "$(value_of GID)" 1234
  rm .env
  : > setup/extra.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "GID es obligatoria y está vacía"
  assert_output_contains ".env no se ha escrito"
  [[ ! -e .env ]]
}

@test "a failing check at the end is an error, with the configuration already saved" {
  step extra <<'STEP'
extra_check() { wizard_error "El servicio extra no responde."; return 1; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "El servicio extra no responde."
  assert_output_contains "La comprobación del paso «extra» ha fallado."
  assert_output_contains "checked mail"
  assert_output_contains "La configuración se ha guardado, pero hay comprobaciones que fallan"
  [[ -s .env ]]
}

@test "an unexpected error before applying says where, and that nothing changed" {
  step extra <<'STEP'
extra_ask() {
  false
}
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "Error inesperado en extra.sh:2 (código 1). No se ha cambiado nada."
  [[ ! -e .env ]]
}

@test "an unexpected error while applying names the step in progress" {
  step extra <<'STEP'
extra_apply() {
  echo before
  ls /no-such-directory-zx9 > /dev/null 2>&1
  echo after
}
STEP
  run ./env.sh --yes
  assert_failure 2
  assert_output_contains "Error inesperado en extra.sh:3 (código 2). Estaba en curso el paso «extra»: puede haber cambios a medias."
  refute_output_contains "after"
  [[ ! -e .env ]]
}

@test "a failure inside a command substitution is left to whoever called it" {
  step extra <<'STEP'
extra_ask() {
  local value
  value="$(false; echo ok)"
  if ! value="$(false)"; then echo "handled"; fi
}
STEP
  run ./env.sh --yes
  assert_success
  assert_output_contains "handled"
  refute_output_contains "Error inesperado"
}

@test "an interruption cancels with code 130 and says that nothing changed" {
  step extra <<'STEP'
extra_ask() { kill -INT $$; sleep 1; }
STEP
  run ./env.sh --yes
  assert_failure 130
  assert_output_contains "Cancelado. No se ha cambiado nada."
  [[ ! -e .env ]]
}

@test "temporary files are removed on exit, whatever happens" {
  step extra <<'STEP'
extra_apply() {
  echo data > source.txt
  wizard_install_file source.txt installed.txt
  _WIZARD_TMP_FILES+=("$PWD/leftover.tmp")
  echo x > leftover.tmp
  false
}
STEP
  run ./env.sh --yes
  assert_failure 1
  [[ -e installed.txt && ! -e leftover.tmp ]]
}

@test "only one run at a time works on the same .env" {
  command -v flock > /dev/null || skip "flock is not available"
  flock . sleep 3 &
  sleep 0.5
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "Hay otra ejecución de ./env.sh en curso sobre .env."
  [[ ! -e .env && ! -e applied.log ]]
  wait
  run ./env.sh --yes
  assert_success
}

@test "files created while applying are private by default (umask 077)" {
  step extra <<'STEP'
extra_apply() { echo x > created-by-step.txt; mkdir created-dir; }
STEP
  run ./env.sh --yes
  assert_success
  assert_equal "$(stat -c %a created-by-step.txt)" 600
  assert_equal "$(stat -c %a created-dir)" 700
}

@test "a run warns about schema variables exported in the environment" {
  LEVEL=B MAIL_MODE=smtp run ./env.sh --yes
  assert_success
  assert_output_contains "LEVEL está exportada en tu entorno"
  assert_output_contains "MAIL_MODE está exportada en tu entorno"
  assert_equal "$(value_of LEVEL)" A
}

# --- renew ------------------------------------------------------------------------------

@test "renew: runs the renew functions in order, asks nothing and does not rewrite the .env" {
  ./env.sh --yes > /dev/null
  step mail <<'STEP'
mail_renew() { echo "renew mail ($MAIL_MODE)"; wizard_mark_changed tls-cert; }
STEP
  step extra <<'STEP'
extra_renew() {
  wizard_is_changed tls-cert && echo "renew extra after mail"
  wizard_is_interactive || echo "not interactive"
  echo x > renewed.txt
  wizard_install_file renewed.txt installed.txt --mode 640
}
STEP
  local before
  before="$(sha256sum .env; stat -c %Y .env)"
  run bash -c './env.sh renew < /dev/null'
  assert_success
  assert_equal "$output" "renew mail (none)
renew extra after mail
not interactive"
  assert_equal "$(sha256sum .env; stat -c %Y .env)" "$before"
  assert_equal "$(stat -c %a installed.txt)" 640
}

@test "renew: needs an installation and takes no options of the assistant" {
  run ./env.sh renew
  assert_failure 1
  assert_output_contains "No hay .env: primero hay que instalar con ./env.sh."
  run ./env.sh renew --yes
  assert_failure 2
  assert_output_contains "La orden «renew» no admite --yes"
}
