#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module observability: the decision kept in a role, in a Compose profile
# or in both; the Docker socket and its group.

load test_helper

setup() {
  STEPS="observability compose"
  setup_project
  rm setup/observability.sh setup/compose.sh
  fake_docker
  sed -i "s|^wizard_steps|WIZARD_DOCKER_SOCKET=\"$FAKE_SOCKET\"\\nwizard_steps|" env.sh
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

# Profile only: the role of the decision is not linked.
project_profile() {
  schema <<'SCHEMA'
# --- Observabilidad ---
# @role=GRAFANA_PORT
GRAFANA_HTTP_PORT=9092
# @role=GRAFANA_PASSWORD @generate=password(24)
GRAFANA_ADMIN_PASSWORD=
# @role=DOCKER_GID
LOGS_DOCKER_GID=
# @role=COMPOSE_PROFILES
COMPOSE_PROFILES=mail
SCHEMA
}

# Role and profile.
project_both() {
  project_profile
  cat >> .env.schema <<'SCHEMA'
# @role=OBSERVABILITY_ENABLED
MONITORING=false
SCHEMA
}

@test "with a profile only: asks, turns the profile on and asks Grafana's port" {
  project_profile
  type_answers "s" "" ""
  assert_success
  assert_output_contains "🔹 Activar la observabilidad (Grafana con los registros de los servicios) (s/N): "
  assert_output_contains "🔹 Puerto de Grafana [9092]: "
  assert_output_contains "  Observabilidad:   sí, Grafana en el puerto 9092"
  assert_equal "$(value_of COMPOSE_PROFILES)" "mail,obs"
  assert_equal "$(value_of LOGS_DOCKER_GID)" "$(stat -c %g "$FAKE_SOCKET")"
  [[ "$(value_of GRAFANA_ADMIN_PASSWORD)" =~ ^[A-Za-z0-9]{24}$ ]]
  refute_output_contains "$(value_of GRAFANA_ADMIN_PASSWORD)"
  run grep -c "OBSERVABILITY" .env
  assert_equal "$output" 0
  # The next time, what is on is the default; turning it off keeps the other profiles.
  type_answers "n" "" ""
  assert_success
  assert_output_contains "(S/n): "
  refute_output_contains "Puerto de Grafana"
  assert_output_contains "  Observabilidad:   no"
  assert_equal "$(value_of COMPOSE_PROFILES)" mail
}

@test "without questions, the answer key of the decision is OBSERVABILITY_ENABLED" {
  project_profile
  printf 'OBSERVABILITY_ENABLED=true\nGRAFANA_HTTP_PORT=9300\n' > answers.env
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of COMPOSE_PROFILES)" "mail,obs"
  assert_equal "$(value_of GRAFANA_HTTP_PORT)" 9300
}

@test "with a role only: no profile and no need for compose" {
  STEPS="observability"
  setup_project
  rm setup/observability.sh
  sed -i "s|^wizard_steps|WIZARD_OBSERVABILITY_PROFILE=\"\"\\nWIZARD_DOCKER_SOCKET=\"$FAKE_SOCKET\"\\nwizard_steps|" env.sh
  schema <<'SCHEMA'
# ¿Monitorizar los servicios?
# @role=OBSERVABILITY_ENABLED
MONITORING=false
SCHEMA
  type_answers "s" ""
  assert_success
  assert_output_contains "🔹 ¿Monitorizar los servicios? (s/N): "
  assert_equal "$(value_of MONITORING)" true
}

@test "with both, they are kept in step; when reading, the role wins" {
  project_both
  type_answers "s" "" ""
  assert_success
  assert_equal "$(value_of MONITORING)" true
  assert_equal "$(value_of COMPOSE_PROFILES)" "mail,obs"
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  # Someone removed the profile by hand: check says so, and the role decides.
  sed -i "s/^COMPOSE_PROFILES=.*/COMPOSE_PROFILES='mail'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "MONITORING y el perfil «obs» de COMPOSE_PROFILES no dicen lo mismo: vuelve a ejecutar ./env.sh observability."
  type_answers "" "" "" -- observability
  assert_success
  assert_output_contains "(S/n): "
  assert_equal "$(value_of COMPOSE_PROFILES)" "mail,obs"
}

@test "without the Docker socket it stays off, and the group is 65534" {
  project_profile
  rm "$FAKE_SOCKET"
  type_answers "s" ""
  assert_success
  assert_output_contains "No existe $FAKE_SOCKET (¿Docker sin root?): la observabilidad lee los registros a través de él. Queda desactivada."
  assert_output_contains "  Observabilidad:   no"
  assert_equal "$(value_of COMPOSE_PROFILES)" mail
  assert_equal "$(value_of LOGS_DOCKER_GID)" 65534
}

@test "neither role nor profile: preflight fails and says how to fix it" {
  sed -i 's/^wizard_steps.*/WIZARD_OBSERVABILITY_PROFILE=""\nwizard_steps observability/' env.sh
  schema <<'SCHEMA'
# @role=GRAFANA_PORT
GRAFANA_HTTP_PORT=9092
SCHEMA
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "La observabilidad no tiene dónde guardarse: enlaza el papel OBSERVABILITY_ENABLED"
  [[ ! -e .env ]]
}

@test "with a profile, compose has to be listed and COMPOSE_PROFILES linked" {
  project_profile
  sed -i 's/^wizard_steps.*/wizard_steps observability/' env.sh
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "El paso «observability» necesita el paso «compose», que no está en la lista de wizard_steps."

  sed -i 's/^wizard_steps.*/wizard_steps observability compose/' env.sh
  sed -i '/@role=COMPOSE_PROFILES/,/^COMPOSE_PROFILES=/d' .env.schema
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "La observabilidad usa el perfil «obs» y el papel COMPOSE_PROFILES no está enlazado en .env.schema."
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_failure 1
  assert_output_contains "El paso «observability» no encuentra en este equipo lo que necesita."
}

@test "the profile has the name the project gives it" {
  project_profile
  sed -i 's/^wizard_steps/WIZARD_OBSERVABILITY_PROFILE=monitoring\nwizard_steps/' env.sh
  type_answers "s" "" ""
  assert_success
  assert_equal "$(value_of COMPOSE_PROFILES)" "mail,monitoring"
}

@test "check: turned on without the socket, or with an empty Grafana password" {
  project_both
  ./env.sh example > /dev/null
  printf 'MONITORING=true\n' > answers.env
  ./env.sh --answers answers.env > /dev/null
  rm "$FAKE_SOCKET"
  run ./env.sh check
  assert_failure 1
  assert_output_contains "La observabilidad está activada y no existe $FAKE_SOCKET."
  : > "$FAKE_SOCKET"
  sed -i "s/^GRAFANA_ADMIN_PASSWORD=.*/GRAFANA_ADMIN_PASSWORD=''/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "GRAFANA_ADMIN_PASSWORD está vacía y la observabilidad está activada."
}
