# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Own step of parity-sensia (sample-sensia/env.sh:338-347 and :435-453):
# the certificates of the gRPC between backend-ws and backend-ner, signed by
# the internal CA, and the public certificate of that CA in the folder of
# each service. The original issues them again on every run; here they are
# kept while they are valid (pki_issue), and renew issues them again when
# they are about to expire.

wizard_step_title "Certificados internos (gRPC entre backend-ws y backend-ner)"
wizard_requires pki tls
wizard_after tls

# The two certificates, as arguments of pki_is_current or pki_issue.
# Usage: _internal_certs_server FUNCTION
_internal_certs_server() {
  "$1" "$WIZARD_TLS_CA_NAME" ner/ner_server --cn backend-ner --server --san "backend-ner, localhost, 127.0.0.1"
}

_internal_certs_client() {
  "$1" "$WIZARD_TLS_CA_NAME" ws/ws_client --cn backend-ws-client --client
}

_internal_certs_current() {
  _internal_certs_server pki_is_current && _internal_certs_client pki_is_current
}

# Issues what is missing or about to expire; marks internal-certs if so.
_internal_certs_issue() {
  local issued=0
  _internal_certs_server pki_issue
  if [[ "$REPLY" == issued ]]; then issued=1; fi
  _internal_certs_client pki_issue
  if [[ "$REPLY" == issued ]]; then issued=1; fi
  if (( issued )); then
    wizard_mark_changed internal-certs
  fi
}

internal_certs_ask() {
  if _internal_certs_current; then
    INTERNAL_CERTS_PLAN=keep
    wizard_ok "ner_server y ws_client siguen valiendo: se mantienen."
  else
    INTERNAL_CERTS_PLAN=issue
    wizard_info "ner_server y ws_client se emiten al guardar, firmados por la CA interna."
  fi
}

internal_certs_summary() {
  if [[ "$INTERNAL_CERTS_PLAN" == keep ]]; then
    wizard_summary_line "gRPC interno" "se mantienen ner_server y ws_client"
  else
    wizard_summary_line "gRPC interno" "se emiten ner_server y ws_client"
  fi
}

internal_certs_apply() {
  local dir
  pki_ca_ensure "$WIZARD_TLS_CA_NAME" "${WIZARD_PKI_ORGANIZATION:+$WIZARD_PKI_ORGANIZATION }CA interna"
  for dir in ws ner app; do
    pki_dir_ensure "$dir"
    pki_publish_ca "$WIZARD_TLS_CA_NAME" "$dir/ca.crt"
  done
  _internal_certs_issue
}

internal_certs_renew() {
  if [[ -f "$(pki_path "$WIZARD_PKI_CA_SUBDIR/$WIZARD_TLS_CA_NAME.crt")" ]]; then
    _internal_certs_issue
  fi
}

internal_certs_check() {
  if ! _internal_certs_current; then
    wizard_error "Faltan ner_server o ws_client, no los firmó la CA interna o caducan pronto: ejecuta ./$(basename -- "$0") internal-certs."
    return 1
  fi
}
