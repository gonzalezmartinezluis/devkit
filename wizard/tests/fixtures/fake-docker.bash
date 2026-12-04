#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
#
# Fake docker for the tests (installed as "docker" by fake_docker in
# test_helper.bash). Logs every call, with the Compose variables it got
# from the environment, and answers as the test asks:
#
#   FAKE_DOCKER_LOG             file where each call is logged
#   FAKE_DOCKER_FAIL            words: compose-version info config ps
#                               certbot (certonly and renew) read (cat of
#                               the certbot volume) volume
#   FAKE_DOCKER_SERVER_VERSION  what "docker version" says (28.1.1)
#   FAKE_DOCKER_USED            variables the compose file uses; "config"
#                               warns about those the --env-file lacks
#   FAKE_DOCKER_NO_VARIABLES    1: this Compose has no "config --variables"
#   FAKE_DOCKER_CONFIG_ERROR    text of an error of "config"
#   FAKE_DOCKER_RUNNING         services that "compose ps" lists as running
#   FAKE_DOCKER_PROJECT         name of the Compose project ("config")
#   FAKE_DOCKER_VOLUMES         volumes that "volume ls" lists
#   FAKE_DOCKER_RUNTIMES        what "info --format {{json .Runtimes}}" says
#
# Let's Encrypt. The certbot data volume is the folder FAKE_DOCKER_LE_DIR
# (live/, renewal/): a container with "--entrypoint cat" reads from it.
# "certonly" and "renew" copy into live/<name>/ the files that are in
# FAKE_DOCKER_LE_NEXT, if it is set (a certificate issued or renewed), and
# "certonly" writes renewal/<name>.conf with the staging or the real
# server; "delete" removes both.
set -uo pipefail

printf '%s | COMPOSE_PROFILES=%s COMPOSE_FILE=%s\n' "$*" "${COMPOSE_PROFILES-<unset>}" \
  "${COMPOSE_FILE-<unset>}" >> "${FAKE_DOCKER_LOG:-/dev/null}"

fails() { [[ " ${FAKE_DOCKER_FAIL-} " == *" $1 "* ]]; }

# certbot in a container: the arguments after the image.
certbot() {
  local command="${1-}" name="" staging=0 file
  shift || true
  while (( $# > 0 )); do
    case "$1" in
      --cert-name) name="$2"; shift ;;
      --staging) staging=1 ;;
    esac
    shift
  done
  case "$command" in
    certonly | renew)
      if fails certbot; then
        echo "An unexpected error occurred: the client lacks sufficient authorization" >&2
        exit 1
      fi
      if [[ -n "${FAKE_DOCKER_LE_NEXT-}" ]]; then
        mkdir -p "$FAKE_DOCKER_LE_DIR/live/$name"
        for file in "$FAKE_DOCKER_LE_NEXT"/*; do
          cp "$file" "$FAKE_DOCKER_LE_DIR/live/$name/"
        done
      fi
      if [[ "$command" == certonly ]]; then
        mkdir -p "$FAKE_DOCKER_LE_DIR/renewal"
        if (( staging )); then
          echo "server = https://acme-staging-v02.api.letsencrypt.org/directory" > "$FAKE_DOCKER_LE_DIR/renewal/$name.conf"
        else
          echo "server = https://acme-v02.api.letsencrypt.org/directory" > "$FAKE_DOCKER_LE_DIR/renewal/$name.conf"
        fi
      fi
      ;;
    delete) rm -rf "$FAKE_DOCKER_LE_DIR/live/$name" "$FAKE_DOCKER_LE_DIR/renewal/$name.conf" ;;
  esac
  exit 0
}

case "${1-}" in
  info)
    fails info && exit 1
    if [[ "${2-}" == --format ]]; then
      runtimes='{"io.containerd.runc.v2":{"path":"runc"},"runc":{"path":"runc"}}'
      echo "${FAKE_DOCKER_RUNTIMES:-$runtimes}"
    fi
    exit 0
    ;;
  version)
    echo "${FAKE_DOCKER_SERVER_VERSION:-28.1.1}"
    exit 0
    ;;
  volume)
    fails volume && exit 1
    for name in ${FAKE_DOCKER_VOLUMES-}; do
      echo "$name"
    done
    exit 0
    ;;
  run)
    shift
    entrypoint=""
    while (( $# > 0 )); do
      case "$1" in
        --rm) shift ;;
        -v | -p | -e | --security-opt | --network | --cap-drop | --user | --name) shift 2 ;;
        --entrypoint) entrypoint="$2"; shift 2 ;;
        -*) shift ;;
        *) shift; break ;; # the image
      esac
    done
    if [[ "$entrypoint" == cat ]]; then
      fails read && exit 1
      exec cat "${FAKE_DOCKER_LE_DIR:-/nonexistent}/${1#/etc/letsencrypt/}"
    fi
    certbot "$@"
    ;;
  compose) ;;
  *) exit 0 ;;
esac
shift

env_file=""
args=()
while (( $# > 0 )); do
  if [[ "$1" == --env-file ]]; then
    env_file="$2"
    shift 2
  else
    args+=("$1")
    shift
  fi
done

case "${args[*]}" in
  "version --short")
    fails compose-version && exit 1
    echo 2.35.1
    ;;
  config)
    fails config && exit 15
    printf 'name: %s\nservices:\n  proxy:\n    image: nginx\n' "${FAKE_DOCKER_PROJECT:-test}"
    ;;
  "config --quiet")
    fails config && { echo "${FAKE_DOCKER_CONFIG_ERROR:-invalid compose project}" >&2; exit 15; }
    for name in ${FAKE_DOCKER_USED-}; do
      if [[ -z "$env_file" ]] || ! grep -q "^$name=" "$env_file"; then
        echo "WARN[0000] The \"$name\" variable is not set. Defaulting to a blank string." >&2
      fi
    done
    ;;
  "config --variables")
    if [[ "${FAKE_DOCKER_NO_VARIABLES-}" == 1 ]]; then
      echo 'unknown flag: --variables' >&2
      exit 16
    fi
    printf '%-20s %-10s %-15s %s\n' NAME REQUIRED "DEFAULT VALUE" "ALTERNATE VALUE"
    for name in ${FAKE_DOCKER_USED-}; do
      printf '%-20s %-10s %-15s %s\n' "$name" false "" ""
    done
    ;;
  "ps --status running --services")
    fails ps && exit 1
    for name in ${FAKE_DOCKER_RUNNING-}; do
      echo "$name"
    done
    ;;
esac
exit 0
