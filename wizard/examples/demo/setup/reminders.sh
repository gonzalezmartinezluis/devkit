# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Own step of the demo: a question that depends on another answer, a rule
# that no type can express and a check.

wizard_step_title "Avisos de vencimiento"
wizard_after vars

reminders_days_valid() {
  if (( $1 >= LOAN_DAYS )); then
    echo "debe ser menor que los días de préstamo ($LOAN_DAYS)"
    return 1
  fi
}

reminders_ask() {
  wizard_ask REMINDERS
  if [[ $REMINDERS == true ]]; then
    wizard_ask REMINDER_DAYS_BEFORE --required --validate reminders_days_valid
  else
    wizard_clear REMINDER_DAYS_BEFORE
  fi
}

reminders_summary() {
  if [[ $REMINDERS == true ]]; then
    wizard_summary_line "Avisos" "sí, $REMINDER_DAYS_BEFORE días antes del vencimiento"
  else
    wizard_summary_line "Avisos" "no"
  fi
}

reminders_check() {
  if [[ $REMINDERS == true ]] && ! reminders_days_valid "${REMINDER_DAYS_BEFORE:-0}" > /dev/null; then
    wizard_error "$(wizard_var_name REMINDER_DAYS_BEFORE) debe ser menor que $(wizard_var_name LOAN_DAYS)."
    return 1
  fi
}
