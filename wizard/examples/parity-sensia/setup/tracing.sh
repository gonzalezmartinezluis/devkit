# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Own step of parity-sensia (sample-sensia/env.sh:688-701): the tracing
# variables follow the "obs" profile that the observability module turns on
# or off. It follows observability, so "./env.sh observability" sets them too.

wizard_step_title "Trazas (OpenTelemetry)"
wizard_requires observability compose
wizard_after observability
wizard_follows observability

# The three values for the profile as it is now. Outputs: REPLY (words)
_tracing_values() {
  if compose_profile_has "$WIZARD_OBSERVABILITY_PROFILE"; then
    REPLY="true false otlp"
  else
    REPLY="false true none"
  fi
}

tracing_apply() {
  local enabled disabled exporter
  _tracing_values
  read -r enabled disabled exporter <<< "$REPLY"
  wizard_set ENABLE_TRACING "$enabled"
  wizard_set OTEL_SDK_DISABLED "$disabled"
  wizard_set OTEL_TRACES_EXPORTER "$exporter"
}

tracing_check() {
  _tracing_values
  if [[ "$ENABLE_TRACING $OTEL_SDK_DISABLED $OTEL_TRACES_EXPORTER" != "$REPLY" ]]; then
    wizard_error "Las variables de trazas no corresponden al perfil «$WIZARD_OBSERVABILITY_PROFILE»: ejecuta ./$(basename -- "$0") observability."
    return 1
  fi
}
