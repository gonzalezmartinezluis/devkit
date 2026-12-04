# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Test module: notifications through a webhook. It only knows role names
# and standard values; every project names its variables as it likes.
#
# Roles: NOTIFY_MODE (required), NOTIFY_URL, NOTIFY_SIGNING_KEY,
# NOTIFY_TIMEOUT (optional: without it the module does not ask and uses 10)
# and NOTIFY_SUMMARY (computed).

wizard_step_title "Avisos"

notify_ask() {
  wizard_ask NOTIFY_MODE
  if [[ $NOTIFY_MODE == webhook ]]; then
    wizard_ask NOTIFY_URL --required
    if wizard_role_bound NOTIFY_TIMEOUT; then
      wizard_ask NOTIFY_TIMEOUT
    fi
  else
    wizard_clear NOTIFY_URL
  fi
  if [[ $NOTIFY_MODE == webhook ]]; then
    wizard_set NOTIFY_SUMMARY "webhook cada ${NOTIFY_TIMEOUT}s"
  else
    wizard_set NOTIFY_SUMMARY "sin avisos"
  fi
}

notify_summary() {
  wizard_summary_line "Avisos" "$NOTIFY_SUMMARY${NOTIFY_URL:+ → $NOTIFY_URL}"
}

notify_check() {
  if [[ $NOTIFY_MODE == webhook && -z $NOTIFY_URL ]]; then
    wizard_error "$(wizard_var_name NOTIFY_URL) está vacía y los avisos están activados."
    return 1
  fi
}
