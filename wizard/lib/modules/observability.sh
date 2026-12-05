# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module observability: Grafana and the logs of the services, on or off.
#
# Roles (observability.roles):
#   OBSERVABILITY_ENABLED  boolean: the decision
#   GRAFANA_PORT           port; asked if linked and turned on
#   GRAFANA_PASSWORD       sensitive; proposes @generate=password(24). It
#                          is never asked: generate it or write it by hand
#   DOCKER_GID             number, computed: the group of the Docker socket,
#                          or 65534 if there is none
#
# The decision is kept in the variable linked to OBSERVABILITY_ENABLED, in
# a Compose profile, or in both; with neither, preflight fails. When
# reading it, the role wins if it is linked; otherwise, the profile.
# Without the role, its answer key is OBSERVABILITY_ENABLED.
#
# Settings:
#   WIZARD_OBSERVABILITY_PROFILE  Compose profile (obs; empty: no profile).
#                                 With a profile, the step compose is needed
#   WIZARD_DOCKER_SOCKET          /var/run/docker.sock
#
# Helpers: none.

wizard_step_title "Observabilidad"

: "${WIZARD_OBSERVABILITY_PROFILE=obs}"
: "${WIZARD_DOCKER_SOCKET:=/var/run/docker.sock}"
if [[ -n "$WIZARD_OBSERVABILITY_PROFILE" ]]; then
  wizard_requires compose
fi

observability_preflight() {
  if [[ -n "$WIZARD_OBSERVABILITY_PROFILE" ]]; then
    if ! wizard_role_bound COMPOSE_PROFILES; then
      wizard_fail "La observabilidad usa el perfil «$WIZARD_OBSERVABILITY_PROFILE» y el papel COMPOSE_PROFILES no está enlazado en $WIZARD_SCHEMA. Enlázalo, o pon WIZARD_OBSERVABILITY_PROFILE=\"\" para no usar perfiles."
    fi
  elif ! wizard_role_bound OBSERVABILITY_ENABLED; then
    wizard_fail "La observabilidad no tiene dónde guardarse: enlaza el papel OBSERVABILITY_ENABLED en $WIZARD_SCHEMA o usa un perfil (WIZARD_OBSERVABILITY_PROFILE)."
  fi
}

# Is it on now? The role wins if it is linked. Outputs: REPLY
_observability_enabled_now() {
  if wizard_role_bound OBSERVABILITY_ENABLED; then
    REPLY="${OBSERVABILITY_ENABLED:-false}"
  elif compose_profile_has "$WIZARD_OBSERVABILITY_PROFILE"; then
    REPLY=true
  else
    REPLY=false
  fi
}

observability_ask() {
  local gid=65534
  _observability_enabled_now
  wizard_set OBSERVABILITY_ENABLED "$REPLY"
  wizard_ask OBSERVABILITY_ENABLED
  if [[ "$OBSERVABILITY_ENABLED" == true && ! -e "$WIZARD_DOCKER_SOCKET" ]]; then
    wizard_warn "No existe $WIZARD_DOCKER_SOCKET (¿Docker sin root?): la observabilidad lee los registros a través de él. Queda desactivada."
    wizard_set OBSERVABILITY_ENABLED false
  fi
  if [[ -e "$WIZARD_DOCKER_SOCKET" ]]; then
    gid="$(stat -L -c %g -- "$WIZARD_DOCKER_SOCKET")"
  fi
  wizard_set DOCKER_GID "$gid"
  if [[ "$OBSERVABILITY_ENABLED" == true ]] && wizard_role_bound GRAFANA_PORT; then
    wizard_ask GRAFANA_PORT --required
  fi
  if [[ -n "$WIZARD_OBSERVABILITY_PROFILE" ]]; then
    if [[ "$OBSERVABILITY_ENABLED" == true ]]; then
      compose_profile_enable "$WIZARD_OBSERVABILITY_PROFILE"
    else
      compose_profile_disable "$WIZARD_OBSERVABILITY_PROFILE"
    fi
  fi
}

observability_summary() {
  if [[ "$OBSERVABILITY_ENABLED" != true ]]; then
    wizard_summary_line "Observabilidad" "no"
  elif wizard_role_bound GRAFANA_PORT; then
    wizard_summary_line "Observabilidad" "sí, Grafana en el puerto $GRAFANA_PORT"
  else
    wizard_summary_line "Observabilidad" "sí"
  fi
}

observability_check() {
  local failed=0 profile_on=false
  _observability_enabled_now
  if wizard_role_bound OBSERVABILITY_ENABLED && [[ -n "$WIZARD_OBSERVABILITY_PROFILE" ]]; then
    if compose_profile_has "$WIZARD_OBSERVABILITY_PROFILE"; then
      profile_on=true
    fi
    if [[ "$REPLY" != "$profile_on" ]]; then
      wizard_error "$(wizard_var_name OBSERVABILITY_ENABLED) y el perfil «$WIZARD_OBSERVABILITY_PROFILE» de $(wizard_var_name COMPOSE_PROFILES) no dicen lo mismo: vuelve a ejecutar ./$(basename -- "$0") observability."
      failed=1
    fi
  fi
  if [[ "$REPLY" == true ]]; then
    if [[ ! -e "$WIZARD_DOCKER_SOCKET" ]]; then
      wizard_error "La observabilidad está activada y no existe $WIZARD_DOCKER_SOCKET."
      failed=1
    fi
    if wizard_role_bound GRAFANA_PASSWORD && [[ -z "$GRAFANA_PASSWORD" ]]; then
      wizard_error "$(wizard_var_name GRAFANA_PASSWORD) está vacía y la observabilidad está activada."
      failed=1
    fi
  fi
  return "$failed"
}
