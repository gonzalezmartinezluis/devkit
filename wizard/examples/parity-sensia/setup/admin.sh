# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Own step of parity-sensia (sample-sensia/env.sh:572-580): the email of
# the initial administrator, admin@<domain without www.> by default. The
# secrets of that step are @generate in the schema.

wizard_step_title "Administrador inicial"
wizard_requires domain
wizard_after domain

admin_ask() {
  wizard_ask DEFAULT_ADMIN_USER --required --default "admin@${DOMAIN_NAME#www.}"
}

admin_summary() {
  wizard_summary_line "Administrador" "$DEFAULT_ADMIN_USER"
}
