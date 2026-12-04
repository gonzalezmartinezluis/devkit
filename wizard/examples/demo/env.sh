#!/usr/bin/env bash
# Demo de wizard: un proyecto inventado mínimo. Ayuda: ./env.sh help
set -Eeuo pipefail
cd "$(dirname "$0")"
# Un proyecto real lleva su copia: source vendor/wizard/wizard.sh
# shellcheck source=/dev/null
source ../../lib/wizard.sh

wizard_project "Biblioteca Municipal"
# shellcheck disable=SC2034  # la lee wizard; dentro de la demo (.gitignore), en un proyecto real ../pki
WIZARD_PKI_DIR="pki"
wizard_steps domain pki tls letsencrypt vars reminders mail observability reload compose
wizard_next_step "docker compose up -d"
wizard_run "$@"
