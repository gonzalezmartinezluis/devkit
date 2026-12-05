# shellcheck shell=bash
# Paso propio de ejemplo. Adáptalo o bórralo (y quítalo de wizard_steps en
# env.sh). El nombre del fichero es el del paso; sus funciones llevan ese
# nombre como prefijo, con los guiones cambiados por guiones bajos.
# Contrato de un paso: docs/step-contract.md de wizard.

wizard_step_title "Aprobación: cuatro ojos"

four_eyes_ask() {
  wizard_ask FOUR_EYES
}

four_eyes_summary() {
  wizard_summary_line "Cuatro ojos" "$([[ $FOUR_EYES == true ]] && echo sí || echo no)"
}
