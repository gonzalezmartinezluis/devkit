#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/steps: loading step files, what they declare and the API of A6.

load test_helper

setup() {
  STEPS="alpha vars beta"
  setup_project
  schema <<'SCHEMA'
# --- App ---
# Etiqueta de A
# @ask @type=port
PORT_A=8080

# @type=domain
SITE=

# @type=boolean @values(true=1, false=0)
FLAG=0

# @sensitive @generate=hex(8)
TOKEN=
SCHEMA
}

@test "the functions of each step run in the order of wizard_steps, phase by phase" {
  local name
  for name in alpha beta; do
    step "$name" <<STEP
wizard_step_title "Paso $name"
${name}_preflight() { echo "preflight $name"; }
${name}_ask() { echo "ask $name"; }
${name}_summary() { echo "summary $name"; }
${name}_apply() { echo "apply $name"; }
${name}_check() { echo "check $name"; }
${name}_renew() { echo "renew $name"; }
STEP
  done
  run ./env.sh --yes
  assert_success
  run grep -E '^(preflight|ask|summary|apply|check|renew) ' <<< "$output"
  assert_equal "$output" "preflight alpha
preflight beta
ask alpha
ask beta
summary alpha
summary beta
apply alpha
apply beta
check alpha
check beta"
  run ./env.sh renew
  assert_success
  assert_equal "$output" "renew alpha
renew beta"
}

@test "a step file is looked up in setup/ first and then among the modules of wizard" {
  mkdir -p lib-copy
  cp -r "$WIZARD_LIB/." lib-copy/
  printf 'wizard_step_title "Del módulo"\n' > lib-copy/modules/alpha.sh
  printf 'wizard_step_title "Otro módulo"\n' > lib-copy/modules/beta.sh
  sed -i "s|^source .*|source lib-copy/wizard.sh|" env.sh
  rm setup/alpha.sh
  printf 'wizard_step_title "Del proyecto"\n' > setup/beta.sh
  run ./env.sh help
  assert_success
  [[ "$output" =~ alpha\ +Del\ módulo ]]
  [[ "$output" =~ beta\ +Del\ proyecto ]]
}

@test "error: a listed step without its file" {
  rm setup/beta.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "No existe el paso «beta»: se busca en setup/beta.sh"
  [[ ! -e .env ]]
}

@test "error: no step file may be called vars" {
  : > setup/vars.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "«vars» es el paso propio de wizard"
}

@test "wizard_requires: the required step must be in the list, in any position" {
  step alpha <<'STEP'
wizard_requires beta
STEP
  run ./env.sh --yes
  assert_success
  step alpha <<'STEP'
wizard_requires gamma beta
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "El paso «alpha» necesita el paso «gamma», que no está en la lista de wizard_steps."
}

@test "wizard_after: if the other step is listed it must come first" {
  step beta <<'STEP'
wizard_after alpha gamma
STEP
  run ./env.sh --yes
  assert_success
  step alpha <<'STEP'
wizard_after beta
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "El paso «alpha» tiene que ir después de «beta» en wizard_steps."
}

# Steps that log each phase, for the tests of wizard_follows. Each
# argument is "name [step it follows...]".
# Usage: logging_steps "alpha" "beta alpha" ...
logging_steps() {
  local spec name follows
  for spec in "$@"; do
    read -r name follows <<< "$spec"
    step "$name" <<STEP
wizard_step_title "Paso $name"
${follows:+wizard_follows $follows}
${name}_preflight() { echo "preflight $name"; }
${name}_ask() { echo "ask $name"; }
${name}_summary() { echo "summary $name"; }
${name}_apply() { echo "apply $name"; }
${name}_check() { echo "check $name"; }
STEP
  done
}

@test "wizard_follows: a partial run also runs the steps that follow a requested one, transitively, in the order of wizard_steps" {
  STEPS="alpha beta gamma delta epsilon vars"
  setup_project
  printf 'A=1\n' > .env.schema
  # beta follows alpha; gamma follows beta (and a step not in the list);
  # epsilon follows gamma and alpha; delta follows nothing.
  logging_steps "alpha" "beta alpha" "gamma beta not-listed" "delta" "epsilon gamma alpha"
  run ./env.sh --yes alpha
  assert_success
  assert_output_contains "Se añade el paso «beta» (Paso beta) porque depende de «alpha»."
  assert_output_contains "Se añade el paso «gamma» (Paso gamma) porque depende de «beta»."
  assert_output_contains "Se añade el paso «epsilon» (Paso epsilon) porque depende de «alpha» y «gamma»."
  refute_output_contains "«delta»"
  # The notice comes at the start, before anything runs.
  [[ "$(grep -n 'Se añade el paso «epsilon»' <<< "$output" | cut -d: -f1)" -lt "$(grep -n '^preflight alpha$' <<< "$output" | cut -d: -f1)" ]]
  run grep -E '^(preflight|ask|summary|apply|check) ' <<< "$output"
  assert_equal "$output" "preflight alpha
preflight beta
preflight gamma
preflight epsilon
ask alpha
ask beta
ask gamma
ask epsilon
summary alpha
summary beta
summary gamma
summary epsilon
apply alpha
apply beta
apply gamma
apply epsilon
check alpha
check beta
check gamma
check delta
check epsilon"
  # It goes one way only: asking for gamma runs gamma and what follows it.
  run ./env.sh --yes gamma
  assert_success
  run grep -E '^apply ' <<< "$output"
  assert_equal "$output" "apply gamma
apply epsilon"
  # A step that follows nothing in the run adds nothing.
  run ./env.sh --yes delta
  assert_success
  refute_output_contains "Se añade el paso"
  run grep -E '^apply ' <<< "$output"
  assert_equal "$output" "apply delta"
}

@test "wizard_follows: the order is that of wizard_steps, even before the step it follows; a complete run is the same as without it" {
  STEPS="alpha beta vars"
  setup_project
  printf 'A=1\n' > .env.schema
  # alpha follows beta, which comes after it: wizard_follows does not ask
  # for an order (that is wizard_after).
  logging_steps "alpha beta" "beta"
  run ./env.sh --yes beta
  assert_success
  assert_output_contains "Se añade el paso «alpha» (Paso alpha) porque depende de «beta»."
  run grep -E '^apply ' <<< "$output"
  assert_equal "$output" "apply alpha
apply beta"
  # A complete run: every step once, in order, and no notice.
  run ./env.sh --yes
  assert_success
  refute_output_contains "Se añade el paso"
  run grep -E '^apply ' <<< "$output"
  assert_equal "$output" "apply alpha
apply beta"
  # A step without a title is named once.
  sed -i '/wizard_step_title/d' setup/alpha.sh
  run ./env.sh --yes beta
  assert_success
  assert_output_contains "Se añade el paso «alpha» porque depende de «beta»."
}

@test "wizard_needs_command: every missing command is reported before anything runs" {
  step alpha <<'STEP'
wizard_needs_command bash no-such-tool-a
alpha_ask() { echo "should not run"; }
STEP
  step beta <<'STEP'
wizard_needs_command no-such-tool-b
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "El paso «alpha» necesita la orden «no-such-tool-a»"
  assert_output_contains "El paso «beta» necesita la orden «no-such-tool-b»"
  refute_output_contains "should not run"
}

@test "declarations are only valid in a step file, outside its functions" {
  step alpha <<'STEP'
alpha_ask() { wizard_step_title "tarde"; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "wizard_step_title solo se puede usar en un fichero de paso"
  wz 'wizard_requires x'
  assert_failure 1
  wz 'wizard_after x'
  assert_failure 1
  wz 'wizard_needs_command x'
  assert_failure 1
  wz 'wizard_follows x'
  assert_failure 1
}

@test "a step with hyphens uses underscores in its functions" {
  STEPS="four-eyes vars"
  setup_project
  printf 'A=1\n' > .env.schema
  step four-eyes <<'STEP'
wizard_step_title "Cuatro ojos"
four_eyes_summary() { wizard_summary_line "Cuatro ojos" "sí"; }
STEP
  run ./env.sh --yes
  assert_success
  assert_output_contains "  Cuatro ojos:      sí"
}

@test "wizard_steps rejects the name wizard" {
  wz 'wizard_steps wizard'
  assert_failure 1
  assert_output_contains "«wizard» es un nombre reservado"
}

@test "error: @ask variables need the step vars" {
  STEPS="alpha"
  setup_project
  run ./env.sh list
  assert_failure 1
  assert_output_contains ".env.schema:4: PORT_A: las variables @ask las pregunta el paso «vars»"
}

# --- State API ---------------------------------------------------------------------

@test "wizard_set validates the type, normalizes and never shows the value" {
  wz_loaded 'wizard_set SITE Portal.Example.ORG; wizard_set PORT_A 9090; wizard_set FLAG true; echo "$SITE $PORT_A $FLAG"'
  assert_success
  assert_equal "$output" "portal.example.org 9090 true"
  wz_loaded 'wizard_set PORT_A s3cr3t-Zx9'
  assert_failure 1
  assert_output_contains "wizard_set: el valor para PORT_A no vale: debe ser un puerto"
  refute_output_contains "Zx9"
  wz_loaded 'wizard_set FLAG 1'
  assert_failure 1
  wz_loaded 'wizard_set NOPE x'
  assert_failure 1
  assert_output_contains "«NOPE» no es una variable del esquema"
  wz_loaded 'wizard_set SITE ""; echo "[$SITE]"'
  assert_equal "$output" "[]"
}

@test "wizard_clear empties variables" {
  wz_loaded 'wizard_clear PORT_A SITE; echo "[$PORT_A][$SITE]"'
  assert_success
  assert_equal "$output" "[][]"
  wz_loaded 'wizard_clear NOPE'
  assert_failure 1
}

@test "wizard_previous gives the value the .env had when the run began" {
  printf "PORT_A='1234'\nFLAG='1'\n" > .env
  wz_loaded 'wizard_set PORT_A 80; echo "$(wizard_previous PORT_A) $(wizard_previous FLAG) [$(wizard_previous SITE)]"'
  assert_success
  assert_equal "$output" "1234 true []"
}

@test "wizard_is_new_install, wizard_is_partial, wizard_is_interactive and wizard_has_step" {
  step alpha <<'STEP'
alpha_ask() {
  wizard_is_new_install && echo "new=yes" || echo "new=no"
  wizard_is_partial && echo "partial=yes" || echo "partial=no"
  wizard_is_interactive && echo "interactive=yes" || echo "interactive=no"
  wizard_has_step beta && echo "beta=yes"
  wizard_has_step gamma || echo "gamma=no"
}
STEP
  run ./env.sh --yes
  assert_success
  assert_output_contains "new=yes"
  assert_output_contains "partial=no"
  assert_output_contains "interactive=no"
  assert_output_contains "beta=yes"
  assert_output_contains "gamma=no"
  type_answers "" -- alpha
  assert_success
  assert_output_contains "new=no"
  assert_output_contains "partial=yes"
  assert_output_contains "interactive=yes"
}

@test "wizard_mark_changed and wizard_is_changed chain steps" {
  step alpha <<'STEP'
alpha_apply() { wizard_mark_changed tls-cert; }
STEP
  step beta <<'STEP'
beta_apply() {
  wizard_is_changed tls-cert && echo "reload proxy"
  wizard_is_changed other || echo "other untouched"
}
STEP
  run ./env.sh --yes
  assert_success
  assert_output_contains "reload proxy"
  assert_output_contains "other untouched"
}

@test "wizard_summary_line aligns labels; wizard_note and wizard_next_step end the run" {
  step alpha <<'STEP'
alpha_summary() {
  wizard_summary_line "Dominio" "portal.example.org"
  wizard_summary_line "Observabilidad" "sí"
  wizard_summary_line "Una etiqueta bastante larga" "valor"
}
alpha_apply() { wizard_note "Importa la CA interna en los equipos."; }
STEP
  sed -i 's/^wizard_run/wizard_next_step "docker compose up -d"\nwizard_run/' env.sh
  run ./env.sh --yes
  assert_success
  assert_output_contains "  Dominio:          portal.example.org"
  assert_output_contains "  Observabilidad:   sí"
  assert_output_contains "  Una etiqueta bastante larga: valor"
  assert_output_contains " Importa la CA interna en los equipos."
  assert_output_contains " Siguiente paso: docker compose up -d"
}

@test "without secrets, notes or next step there is no final notice" {
  printf 'A=1\n' > .env.schema
  run ./env.sh --yes
  assert_success
  # Only the two lines of the opening banner.
  [[ "$(grep -c '^=====' <<< "$output")" -eq 2 ]]
}

@test "the step vars asks, by sections, the @ask variables nobody asked before it" {
  schema <<'SCHEMA'
# --- Uno ---
# Primera
# @ask
FIRST=a
# No se pregunta
SILENT=x
# --- Dos ---
# Segunda
# @ask
SECOND=b
# Tercera
# @ask @sensitive
THIRD=
SCHEMA
  step alpha <<'STEP'
alpha_ask() { wizard_ask SECOND; }
STEP
  type_answers "dos" "uno" "tres" "s"
  assert_success
  # alpha asks SECOND; vars asks FIRST and THIRD, not SECOND again nor SILENT.
  assert_equal "$(grep -c 'Segunda' <<< "${output%%--- Resumen*}")" 1
  assert_output_contains "· Uno"
  assert_output_contains "· Dos"
  refute_output_contains "No se pregunta"
  assert_output_contains "  Primera:          uno"
  assert_output_contains "  Tercera:          definida"
  refute_output_contains "tres"
  run env_body
  assert_output_contains "FIRST='uno'"
  assert_output_contains "SECOND='dos'"
  assert_output_contains "THIRD='tres'"
  assert_output_contains "SILENT='x'"
}
