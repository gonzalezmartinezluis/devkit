# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module mail: outgoing mail through an SMTP server with a password, the
# organisation's relay, SMTP with OAuth2, or no mail at all.
#
# Roles (mail.roles). Only MAIL_MODE has to be linked; a role left out is
# neither asked nor stored.
#   MAIL_MODE                 enum(none, smtp, relay, oauth2), required
#   MAIL_HOST                 domain
#   MAIL_PORT                 port: 587 by default, 25 for a relay. A
#                             standard port (25, 465, 587) is proposed again
#                             when the mode changes
#   MAIL_TLS                  enum(starttls, tls, none), computed: tls with
#                             port 465; for a relay, asked; starttls otherwise
#   MAIL_USERNAME, MAIL_PASSWORD (sensitive)
#   MAIL_FROM_ADDRESS         email; proposes the user name
#   MAIL_FROM_NAME
#   MAIL_OAUTH_GRANT          enum(client_credentials, refresh_token)
#   MAIL_OAUTH_TOKEN_URL      url
#   MAIL_OAUTH_CLIENT_ID, MAIL_OAUTH_CLIENT_SECRET (sensitive),
#   MAIL_OAUTH_REFRESH_TOKEN (sensitive), MAIL_OAUTH_SCOPE
#
# A mode is offered only if the project linked every role it needs:
#   smtp    MAIL_HOST, MAIL_PORT, MAIL_USERNAME, MAIL_PASSWORD
#   relay   MAIL_HOST, MAIL_PORT
#   oauth2  MAIL_HOST, MAIL_PORT, MAIL_USERNAME, MAIL_OAUTH_TOKEN_URL,
#           MAIL_OAUTH_CLIENT_ID, MAIL_OAUTH_CLIENT_SECRET
#   none    always
# Without MAIL_OAUTH_GRANT the grant is refresh_token if
# MAIL_OAUTH_REFRESH_TOKEN is linked and client_credentials otherwise.
# Without MAIL_TLS, a relay is not asked about STARTTLS.
#
# Answer keys of questions that are not roles: MAIL_OAUTH_PROVIDER
# (microsoft365, google or other), MAIL_OAUTH_TENANT and
# MAIL_RELAY_STARTTLS (s or n). Without questions and without
# MAIL_OAUTH_PROVIDER, the provider is the one of the current token URL, or
# "other", which takes every value from the answers file.
#
# Settings: none. Helpers: none.

wizard_step_title "Correo saliente"

_mail_bound() {
  local role
  for role in "$@"; do
    wizard_role_bound "$role" || return 1
  done
}

#######################################
# The modes the project can store, in the order of the menu.
# Outputs: REPLY
#######################################
_mail_modes() {
  local modes=""
  if _mail_bound MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_PASSWORD; then
    modes+=" smtp"
  fi
  if _mail_bound MAIL_HOST MAIL_PORT; then
    modes+=" relay"
  fi
  if _mail_bound MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_OAUTH_TOKEN_URL MAIL_OAUTH_CLIENT_ID \
    MAIL_OAUTH_CLIENT_SECRET; then
    modes+=" oauth2"
  fi
  REPLY="${modes# } none"
  REPLY="${REPLY# }"
}

# The OAuth2 grant in use. Outputs: REPLY
_mail_grant() {
  if wizard_role_bound MAIL_OAUTH_GRANT && [[ -n "$MAIL_OAUTH_GRANT" ]]; then
    REPLY="$MAIL_OAUTH_GRANT"
  elif wizard_role_bound MAIL_OAUTH_REFRESH_TOKEN; then
    REPLY=refresh_token
  else
    REPLY=client_credentials
  fi
}

_mail_clear_oauth() {
  wizard_clear MAIL_OAUTH_GRANT MAIL_OAUTH_TOKEN_URL MAIL_OAUTH_CLIENT_ID MAIL_OAUTH_CLIENT_SECRET \
    MAIL_OAUTH_REFRESH_TOKEN MAIL_OAUTH_SCOPE
}

# Explains each offered option above a menu, only to a person.
# Arguments: KIND (modes or providers) VALUE...
_mail_explain() {
  local kind="$1" value
  shift
  if ! wizard_is_interactive; then
    return 0
  fi
  for value in "$@"; do
    case "$kind:$value" in
      modes:smtp) echo "  smtp:   servidor SMTP con usuario y contraseña" ;;
      modes:relay) echo "  relay:  relay del organismo, sin autenticación (autoriza por IP)" ;;
      modes:oauth2) echo "  oauth2: SMTP con OAuth2 (Microsoft 365, Google Workspace u otro proveedor)" ;;
      modes:none) echo "  none:   sin correo" ;;
      providers:microsoft365) echo "  microsoft365: Microsoft 365 (Exchange Online)" ;;
      providers:google) echo "  google:       Google Workspace" ;;
      providers:other) echo "  other:        otro proveedor (Keycloak u otros)" ;;
    esac
  done
}

# Guidance for a person; without questions it would only be noise.
_mail_advise() {
  if wizard_is_interactive; then
    wizard_warn "$*"
  fi
}

mail_ask() {
  local modes previous="$MAIL_MODE"
  _mail_modes
  modes="$REPLY"
  # SC2086: one argument per mode.
  # shellcheck disable=SC2086
  _mail_explain modes $modes
  wizard_ask MAIL_MODE --options "$modes"
  if [[ " $modes " != *" $MAIL_MODE "* ]]; then
    return 0 # without questions: the error is already noted
  fi
  # A standard port belongs to the mode it was chosen for.
  if [[ "$MAIL_MODE" != "$previous" ]] && [[ "$MAIL_PORT" == 25 || "$MAIL_PORT" == 465 || "$MAIL_PORT" == 587 ]]; then
    wizard_clear MAIL_PORT
  fi
  case "$MAIL_MODE" in
    none)
      wizard_clear MAIL_HOST MAIL_PORT MAIL_TLS MAIL_USERNAME MAIL_PASSWORD MAIL_FROM_ADDRESS MAIL_FROM_NAME
      _mail_clear_oauth
      _mail_advise "Sin correo, la aplicación no podrá enviar ningún mensaje."
      return 0
      ;;
    smtp) _mail_ask_smtp ;;
    relay) _mail_ask_relay ;;
    oauth2) _mail_ask_oauth2 ;;
  esac
  _mail_set_tls
  _mail_ask_sender
}

_mail_ask_smtp() {
  _mail_clear_oauth
  wizard_ask MAIL_HOST --required
  wizard_ask MAIL_PORT --required --default 587
  wizard_ask MAIL_USERNAME --required
  wizard_ask MAIL_PASSWORD --required
}

_mail_ask_relay() {
  _mail_clear_oauth
  wizard_clear MAIL_USERNAME MAIL_PASSWORD
  _mail_advise "El relay tiene que aceptar correo de la IP de este equipo."
  wizard_ask MAIL_HOST --required
  wizard_ask MAIL_PORT --required --default 25
}

# --validate for the tenant: a GUID or a domain such as contoso.onmicrosoft.com.
_mail_tenant_valid() {
  local LC_ALL=C
  if [[ ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
    echo "debe ser el identificador del directorio (un GUID) o su dominio"
    return 1
  fi
}

#######################################
# Which OAuth2 provider: it is not stored, it is read from the token URL.
# Google needs a refresh token, so it is offered only if the project can
# store one.
# Outputs: MAIL_OAUTH_PROVIDER (empty if the answer was not valid)
#######################################
_mail_ask_provider() {
  local options="microsoft365 google other" current=other type
  if ! wizard_role_bound MAIL_OAUTH_REFRESH_TOKEN; then
    options="microsoft365 other"
  fi
  case "$MAIL_OAUTH_TOKEN_URL" in
    *login.microsoftonline.com/*) current=microsoft365 ;;
    https://oauth2.googleapis.com/token) current=google ;;
    "")
      if wizard_is_interactive; then
        current=microsoft365
      fi
      ;;
  esac
  if [[ " $options " != *" $current "* ]]; then
    current=other
  fi
  type="enum(${options// /, })"
  # SC2086: one argument per provider.
  # shellcheck disable=SC2086
  _mail_explain providers $options
  MAIL_OAUTH_PROVIDER=""
  wizard_prompt MAIL_OAUTH_PROVIDER "Proveedor de OAuth2" --type "$type" --default "$current" --required
}

_mail_ask_oauth2() {
  local tenant=""
  wizard_clear MAIL_PASSWORD
  _mail_ask_provider
  case "$MAIL_OAUTH_PROVIDER" in
    microsoft365)
      _mail_advise "Microsoft 365: hace falta una aplicación en Entra ID con el permiso SMTP.SendAsApp y el buzón autorizado en Exchange."
      if [[ "$MAIL_OAUTH_TOKEN_URL" =~ login\.microsoftonline\.com/([^/]+)/ ]]; then
        tenant="${BASH_REMATCH[1]}"
      fi
      MAIL_OAUTH_TENANT=""
      wizard_prompt MAIL_OAUTH_TENANT "ID del tenant (directorio) de Entra ID" --required --default "$tenant" \
        --validate _mail_tenant_valid
      wizard_set MAIL_HOST smtp.office365.com
      wizard_set MAIL_PORT 587
      if [[ -n "$MAIL_OAUTH_TENANT" ]]; then
        wizard_set MAIL_OAUTH_TOKEN_URL "https://login.microsoftonline.com/$MAIL_OAUTH_TENANT/oauth2/v2.0/token"
      fi
      if wizard_role_bound MAIL_OAUTH_GRANT; then
        wizard_set MAIL_OAUTH_GRANT client_credentials
      fi
      _mail_grant
      if [[ "$REPLY" == client_credentials ]]; then
        wizard_set MAIL_OAUTH_SCOPE https://outlook.office365.com/.default
      elif wizard_role_bound MAIL_OAUTH_SCOPE; then
        wizard_ask MAIL_OAUTH_SCOPE
      fi
      ;;
    google)
      _mail_advise "Google Workspace: hace falta un cliente OAuth y un testigo de refresco del buzón con el ámbito https://mail.google.com/."
      wizard_set MAIL_HOST smtp.gmail.com
      wizard_set MAIL_PORT 587
      wizard_set MAIL_OAUTH_TOKEN_URL https://oauth2.googleapis.com/token
      if wizard_role_bound MAIL_OAUTH_GRANT; then
        wizard_set MAIL_OAUTH_GRANT refresh_token
      fi
      wizard_clear MAIL_OAUTH_SCOPE
      ;;
    other)
      wizard_ask MAIL_HOST --required
      wizard_ask MAIL_PORT --required --default 587
      if wizard_role_bound MAIL_OAUTH_GRANT; then
        if wizard_role_bound MAIL_OAUTH_REFRESH_TOKEN; then
          wizard_ask MAIL_OAUTH_GRANT --required --default client_credentials \
            --options "client_credentials refresh_token"
        else
          wizard_ask MAIL_OAUTH_GRANT --required --default client_credentials --options client_credentials
        fi
      fi
      wizard_ask MAIL_OAUTH_TOKEN_URL --required
      if wizard_role_bound MAIL_OAUTH_SCOPE; then
        wizard_ask MAIL_OAUTH_SCOPE
      fi
      ;;
    *) return 0 ;; # without questions: the error is already noted
  esac
  wizard_ask MAIL_USERNAME --required
  wizard_ask MAIL_OAUTH_CLIENT_ID --required
  wizard_ask MAIL_OAUTH_CLIENT_SECRET --required
  _mail_grant
  if [[ "$REPLY" == refresh_token ]]; then
    wizard_ask MAIL_OAUTH_REFRESH_TOKEN --required
  else
    wizard_clear MAIL_OAUTH_REFRESH_TOKEN
  fi
}

# Port 465 is TLS from the start; a relay may not support STARTTLS.
_mail_set_tls() {
  local default=s
  if [[ "$MAIL_PORT" == 465 ]]; then
    wizard_set MAIL_TLS tls
  elif [[ "$MAIL_MODE" == relay ]] && wizard_role_bound MAIL_TLS; then
    if [[ "$MAIL_TLS" == none ]]; then
      default=n
    fi
    if wizard_confirm "¿El relay admite STARTTLS (cifrado)?" "$default" MAIL_RELAY_STARTTLS; then
      wizard_set MAIL_TLS starttls
    else
      wizard_set MAIL_TLS none
    fi
  else
    wizard_set MAIL_TLS starttls
  fi
}

_mail_ask_sender() {
  local default="$MAIL_FROM_ADDRESS"
  if wizard_role_bound MAIL_FROM_ADDRESS; then
    if [[ -z "$default" && "$MAIL_USERNAME" == *@*.* ]]; then
      default="$MAIL_USERNAME"
    fi
    if [[ -z "$default" ]] && wizard_has_step domain && [[ -n "${DOMAIN_NAME-}" ]]; then
      default="noreply@$DOMAIN_NAME"
    fi
    wizard_ask MAIL_FROM_ADDRESS --required --default "$default"
  fi
  if wizard_role_bound MAIL_FROM_NAME; then
    wizard_ask MAIL_FROM_NAME --required
  fi
}

mail_summary() {
  local security
  case "$MAIL_TLS" in
    starttls) security="STARTTLS" ;;
    tls) security="TLS" ;;
    *) security="sin cifrar" ;;
  esac
  case "$MAIL_MODE" in
    none)
      wizard_summary_line "Correo" "no"
      return 0
      ;;
    smtp) wizard_summary_line "Correo" "SMTP con usuario, $MAIL_HOST:$MAIL_PORT ($security)" ;;
    relay) wizard_summary_line "Correo" "relay sin autenticación, $MAIL_HOST:$MAIL_PORT ($security)" ;;
    oauth2)
      _mail_grant
      wizard_summary_line "Correo" "OAuth2 ($REPLY), $MAIL_HOST:$MAIL_PORT ($security)"
      ;;
  esac
  if wizard_role_bound MAIL_FROM_ADDRESS; then
    if wizard_role_bound MAIL_FROM_NAME && [[ -n "$MAIL_FROM_NAME" ]]; then
      wizard_summary_line "Remitente" "$MAIL_FROM_NAME <$MAIL_FROM_ADDRESS>"
    else
      wizard_summary_line "Remitente" "$MAIL_FROM_ADDRESS"
    fi
  fi
}

# check: names every linked role that the mode needs and is empty.
_mail_need() {
  local role
  for role in "$@"; do
    if wizard_role_bound "$role" && [[ -z "${!role}" ]]; then
      wizard_error "$(wizard_var_name "$role") está vacía y el correo es «$MAIL_MODE»."
      failed=1
    fi
  done
}

mail_check() {
  local modes failed=0
  _mail_modes
  modes="$REPLY"
  if [[ " $modes " != *" $MAIL_MODE "* ]]; then
    wizard_error "$(wizard_var_name MAIL_MODE) vale «$MAIL_MODE», pero el proyecto no tiene enlazados los papeles que necesita ese modo (admite: ${modes// /, })."
    return 1
  fi
  case "$MAIL_MODE" in
    none) return 0 ;;
    smtp) _mail_need MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_PASSWORD ;;
    relay) _mail_need MAIL_HOST MAIL_PORT ;;
    oauth2)
      _mail_need MAIL_HOST MAIL_PORT MAIL_USERNAME MAIL_OAUTH_TOKEN_URL MAIL_OAUTH_CLIENT_ID MAIL_OAUTH_CLIENT_SECRET
      _mail_grant
      if [[ "$REPLY" == refresh_token ]]; then
        _mail_need MAIL_OAUTH_REFRESH_TOKEN
      fi
      ;;
  esac
  _mail_need MAIL_FROM_ADDRESS
  return "$failed"
}
