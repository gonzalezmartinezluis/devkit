#!/usr/bin/env bash
# Asistente de instalación: pregunta, genera los secretos y escribe el .env.
# Ayuda: ./env.sh help
set -Eeuo pipefail
cd "$(dirname "$0")"
# shellcheck source=/dev/null
source vendor/wizard/wizard.sh

wizard_project "Mi proyecto"
wizard_steps vars four-eyes
wizard_next_step "docker compose up -d"
wizard_run "$@"
