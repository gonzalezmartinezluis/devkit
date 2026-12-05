# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module domain: the name the application is opened with, the ports the
# proxy publishes and the public address derived from them.
#
# Roles (domain.roles):
#   DOMAIN_NAME  domain, required. Asked.
#   PORT_HTTP    publish. Asked if linked; otherwise 80.
#   PORT_HTTPS   publish. Asked if linked; otherwise 443.
#   PUBLIC_URL   url, computed: https://DOMAIN_NAME, with the port unless it
#                is 443. A value changed by hand in the .env is kept, with
#                a warning.
#
# Settings: none.
#
# Helpers:
#   domain_url   prints https://DOMAIN_NAME[:port] from the current values

wizard_step_title "Dominio y puertos"

domain_url() {
  local port="${PORT_HTTPS##*:}"
  port="${port:-443}"
  if [[ "$port" == 443 ]]; then
    printf 'https://%s\n' "$DOMAIN_NAME"
  else
    printf 'https://%s:%s\n' "$DOMAIN_NAME" "$port"
  fi
}

# --validate for PORT_HTTPS: HTTP and HTTPS cannot share a port.
_domain_port_differs() {
  if wizard_role_bound PORT_HTTP && [[ "${1##*:}" == "${PORT_HTTP##*:}" ]]; then
    echo "no puede ser el mismo que el HTTP (${PORT_HTTP##*:})"
    return 1
  fi
}

domain_ask() {
  local derived_before
  # What the address would have been with the values of the .env: if the
  # stored one differs, someone changed it by hand.
  derived_before="$(domain_url)"
  wizard_ask DOMAIN_NAME --required
  if wizard_role_bound PORT_HTTP; then
    wizard_ask PORT_HTTP --required
  fi
  if wizard_role_bound PORT_HTTPS; then
    wizard_ask PORT_HTTPS --required --validate _domain_port_differs
  fi
  _DOMAIN_URL_KEPT=0
  if [[ -z "$DOMAIN_NAME" ]]; then
    return 0 # without questions: the error is already noted
  fi
  if [[ -z "$PUBLIC_URL" || "$PUBLIC_URL" == "$derived_before" \
    || "$PUBLIC_URL" =~ ^http://(127\.0\.0\.1|localhost)(:|/|$) ]]; then
    wizard_set PUBLIC_URL "$(domain_url)"
  else
    _DOMAIN_URL_KEPT=1
    wizard_warn "$(wizard_var_name PUBLIC_URL) se cambió a mano en $WIZARD_ENV_FILE: se mantiene ($PUBLIC_URL)."
  fi
}

domain_summary() {
  wizard_summary_line "Dominio" "$DOMAIN_NAME"
  if wizard_role_bound PORT_HTTP || wizard_role_bound PORT_HTTPS; then
    wizard_summary_line "Puertos" "HTTP $PORT_HTTP, HTTPS $PORT_HTTPS"
  fi
  if (( ${_DOMAIN_URL_KEPT:-0} )); then
    wizard_summary_line "Dirección" "$PUBLIC_URL (cambiada a mano)"
  else
    wizard_summary_line "Dirección" "$PUBLIC_URL"
  fi
}

domain_check() {
  if [[ -z "$DOMAIN_NAME" ]]; then
    wizard_error "$(wizard_var_name DOMAIN_NAME) está vacía: la aplicación necesita su dominio."
    return 1
  fi
}
