#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module compose, with the fake docker of tests/fixtures/fake-docker.bash.

load test_helper

setup() {
  STEPS="extra compose"
  setup_project
  rm setup/compose.sh
  fake_docker
  schema <<'SCHEMA'
# --- Contenedores ---
# @role=COMPOSE_PROFILES
APP_PROFILES=
# @role=COMPOSE_FILE
APP_COMPOSE_FILES=

# Puerto de la aplicación
# @type=port
APP_PORT=8080
SCHEMA
  ./env.sh example > /dev/null
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

# --- Profiles and files -------------------------------------------------------------

@test "profiles are added and removed without touching the others" {
  printf "APP_PROFILES='llm, obs,,mail '\n" > .env
  step extra <<'STEP'
extra_ask() {
  compose_profile_has obs && echo "has obs"
  compose_profile_has ob || echo "no ob"
  compose_profile_enable gpu
  compose_profile_enable llm
  compose_profile_disable obs
  compose_profile_disable missing
}
STEP
  run ./env.sh --yes
  assert_success
  assert_output_contains "has obs"
  assert_output_contains "no ob"
  assert_equal "$(value_of APP_PROFILES)" "llm,mail,gpu"
  step extra <<'STEP'
extra_ask() { compose_profile_disable llm; compose_profile_disable mail; compose_profile_disable gpu; }
STEP
  run ./env.sh --yes
  assert_success
  assert_equal "$(value_of APP_PROFILES)" ""
}

@test "a profile name that is not valid is rejected" {
  step extra <<'STEP'
extra_ask() { compose_profile_enable "a,b"; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "compose_profile_enable: «a,b» no es un nombre de perfil válido"
  [[ ! -e .env ]]
}

@test "compose_files_set joins existing files with colons" {
  touch docker-compose.yml gpu.yml
  step extra <<'STEP'
extra_ask() { compose_files_set docker-compose.yml gpu.yml; }
STEP
  run ./env.sh --yes
  assert_success
  assert_equal "$(value_of APP_COMPOSE_FILES)" "docker-compose.yml:gpu.yml"
  step extra <<'STEP'
extra_ask() { compose_files_set docker-compose.yml missing.yml; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "compose_files_set: no existe missing.yml."
}

@test "a helper that needs a role the project did not link fails and says so" {
  schema <<'SCHEMA'
# @type=port
APP_PORT=8080
SCHEMA
  step extra <<'STEP'
extra_ask() { compose_profile_enable obs; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "compose_profile_enable necesita el papel COMPOSE_PROFILES del módulo compose, y no está enlazado en .env.schema"
  step extra <<'STEP'
extra_ask() { compose_files_set docker-compose.yml; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "compose_files_set necesita el papel COMPOSE_FILE"
}

@test "Compose gets the profiles and files by the names it expects, and the project's .env" {
  touch docker-compose.yml gpu.yml
  step extra <<'STEP'
extra_ask() { compose_profile_enable obs; compose_files_set docker-compose.yml gpu.yml; }
STEP
  run ./env.sh --yes
  assert_success
  run grep -c "^compose --env-file .env config --quiet | COMPOSE_PROFILES=obs COMPOSE_FILE=docker-compose.yml:gpu.yml$" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
}

@test "compose_service_running asks Compose which services are running" {
  step extra <<'STEP'
extra_renew() {
  if compose_service_running proxy; then echo "proxy: running"; else echo "proxy: stopped"; fi
}
STEP
  ./env.sh --yes > /dev/null
  FAKE_DOCKER_RUNNING="db proxy" run ./env.sh renew
  assert_success
  assert_output_contains "proxy: running"
  FAKE_DOCKER_RUNNING="db proxy-old" run ./env.sh renew
  assert_output_contains "proxy: stopped"
  FAKE_DOCKER_FAIL="ps" run ./env.sh renew
  assert_output_contains "proxy: stopped"
}

@test "compose_run runs docker compose with the project's .env, profiles and files" {
  touch docker-compose.yml gpu.yml
  step extra <<'STEP'
extra_ask() { compose_profile_enable obs; compose_files_set docker-compose.yml gpu.yml; }
extra_renew() { compose_run exec -T proxy nginx -s reload; }
STEP
  ./env.sh --yes > /dev/null
  run ./env.sh renew
  assert_success
  run grep -c "^compose --env-file .env exec -T proxy nginx -s reload | COMPOSE_PROFILES=obs COMPOSE_FILE=docker-compose.yml:gpu.yml$" "$FAKE_DOCKER_LOG"
  assert_equal "$output" 1
}

# --- preflight ------------------------------------------------------------------------

@test "preflight: Docker Compose v2, access to Docker and the minimum version" {
  FAKE_DOCKER_FAIL="compose-version info" run ./env.sh --yes
  assert_failure 1
  assert_output_contains "Falta Docker Compose v2 («docker compose»)."
  assert_output_contains "No hay acceso a Docker"
  assert_output_contains "Instala o arregla lo que falta y vuelve a ejecutar ./env.sh."
  [[ ! -e .env ]]

  sed -i 's/^wizard_steps/WIZARD_COMPOSE_MIN_DOCKER=28.2\nwizard_steps/' env.sh
  FAKE_DOCKER_SERVER_VERSION=28.1.1 run ./env.sh --yes
  assert_failure 1
  assert_output_contains "Docker 28.1.1: hace falta el 28.2 o posterior."
  FAKE_DOCKER_SERVER_VERSION=28.10.0+dfsg run ./env.sh --yes
  assert_success
  FAKE_DOCKER_SERVER_VERSION=29 run ./env.sh --yes
  assert_success

  sed -i 's/^WIZARD_COMPOSE_MIN_DOCKER=.*/WIZARD_COMPOSE_MIN_DOCKER=v28/' env.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "WIZARD_COMPOSE_MIN_DOCKER debe ser una versión, como 28 o 27.5."
}

@test "preflight: without docker, the step cannot even load" {
  # Only the tools of A2, without docker, whatever this machine has.
  local tool
  mkdir tools
  for tool in bash env flock grep sed openssl \
    basename cat chgrp chmod cp date dirname mktemp mv realpath rm sha256sum stat; do
    ln -s "$(PATH=/usr/bin:/bin command -v "$tool")" "tools/$tool"
  done
  PATH="$PWD/tools" run ./env.sh --yes
  assert_failure 1
  assert_output_contains "El paso «compose» necesita la orden «docker», que no está instalada."
}

@test "preflight runs in check too" {
  FAKE_DOCKER_FAIL=info run ./env.sh check
  assert_failure 1
  assert_output_contains "No hay acceso a Docker"
  assert_output_contains "El paso «compose» no encuentra en este equipo lo que necesita."
}

# --- check -----------------------------------------------------------------------

@test "check: Compose accepts the configuration; unused variables are only reported" {
  ./env.sh --yes > /dev/null
  FAKE_DOCKER_USED="APP_PORT" run ./env.sh check
  assert_success
  assert_output_contains "Docker Compose acepta la configuración y tiene definidas todas sus variables."
  refute_output_contains "El compose no usa"
  FAKE_DOCKER_USED="" run ./env.sh check
  assert_success
  assert_output_contains "El compose no usa 1 variable(s) de .env.schema (la aplicación puede leerlas por otra vía): APP_PORT"
}

@test "check fails with a variable of the compose that is not in the schema" {
  ./env.sh --yes > /dev/null
  printf "GHOST='x'\n" >> .env
  FAKE_DOCKER_USED="APP_PORT GHOST" run ./env.sh check
  assert_failure 1
  assert_output_contains "El compose usa GHOST, que no está en .env.schema."
  refute_output_contains "no la define"
  assert_output_contains "La comprobación del paso «compose» ha fallado."
}

@test "check fails with a variable of the compose that the .env does not define" {
  ./env.sh --yes > /dev/null
  sed -i '/^APP_PORT=/d' .env
  FAKE_DOCKER_USED="APP_PORT" run ./env.sh check
  assert_failure 1
  assert_output_contains "El compose usa APP_PORT y .env no la define."
}

@test "check fails if Compose does not accept the configuration, and shows why" {
  ./env.sh --yes > /dev/null
  FAKE_DOCKER_FAIL=config FAKE_DOCKER_CONFIG_ERROR="services.app.ports must be a list" run ./env.sh check
  assert_failure 1
  assert_output_contains "Docker Compose no acepta la configuración con .env:"
  assert_output_contains "    services.app.ports must be a list"
}

@test "check: without «config --variables», the variables are read from the compose files" {
  cat > docker-compose.yml <<'YAML'
services:
  app:
    image: "example/app:${APP_TAG:-latest}"
    ports: ["$APP_PORT:8080"]
    command: ["sh", "-c", "echo $${HOME} $$PATH"]
YAML
  ./env.sh --yes > /dev/null
  FAKE_DOCKER_NO_VARIABLES=1 run ./env.sh check
  assert_failure 1
  assert_output_contains "El compose usa APP_TAG, que no está en .env.schema."
  refute_output_contains "HOME"
  refute_output_contains "PATH"
  refute_output_contains "usa APP_PORT"

  # WIZARD_COMPOSE_SCAN_FILES says where to look instead.
  printf 'services: {}\n' > other.yml
  sed -i 's/^wizard_steps/WIZARD_COMPOSE_SCAN_FILES="other.yml"\nwizard_steps/' env.sh
  FAKE_DOCKER_NO_VARIABLES=1 run ./env.sh check
  assert_success
}

@test "the check runs at the end of every run; if it fails, the .env is already saved" {
  FAKE_DOCKER_USED="GHOST" run ./env.sh --yes
  assert_failure 1
  assert_output_contains ".env guardado."
  assert_output_contains "El compose usa GHOST, que no está en .env.schema."
  assert_output_contains "La configuración se ha guardado, pero hay comprobaciones que fallan"
  [[ -f .env ]]
}

@test "the four modules run with nothing but the tools of A2 and docker" {
  STEPS="domain mail observability compose"
  setup_project
  rm setup/*.sh
  fake_docker
  sed -i "s|^wizard_steps|WIZARD_DOCKER_SOCKET=\"$FAKE_SOCKET\"\\nwizard_steps|" env.sh
  local tool
  mkdir tools
  for tool in bash env flock grep sed openssl \
    basename cat chgrp chmod cp date dirname mktemp mv realpath rm sha256sum stat; do
    ln -s "$(PATH=/usr/bin:/bin command -v "$tool")" "tools/$tool"
  done
  ln -s "$BATS_TEST_TMPDIR/bin/docker" tools/docker
  PATH="$PWD/tools" ./env.sh scaffold domain mail observability compose > .env.schema
  PATH="$PWD/tools" ./env.sh example > /dev/null
  cat > answers.env <<'ANSWERS'
DOMAIN_NAME=portal.example.org
MAIL_MODE=smtp
MAIL_HOST=smtp.example.org
MAIL_USERNAME=envios@example.org
MAIL_PASSWORD=p
MAIL_FROM_NAME=Avisos
OBSERVABILITY_ENABLED=true
ANSWERS
  local command
  for command in "--answers answers.env" "--yes mail" check renew list; do
    # shellcheck disable=SC2086
    PATH="$PWD/tools" FAKE_DOCKER_USED="DOMAIN_NAME GRAFANA_PORT" run ./env.sh $command
    assert_success
    refute_output_contains "command not found"
    refute_output_contains "orden no encontrada"
  done
  assert_equal "$(value_of COMPOSE_PROFILES)" obs
  assert_equal "$(value_of MAIL_FROM_ADDRESS)" envios@example.org
}
