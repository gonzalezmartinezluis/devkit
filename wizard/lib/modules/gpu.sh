# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Module gpu: the acceleration a container gets (a local model, video...):
# none, NVIDIA with CUDA, AMD with ROCm, or Vulkan.
#
# Roles (gpu.roles):
#   GPU_ACCELERATION  enum(cpu, nvidia, rocm, vulkan), required
#   VIDEO_GID         computed: the group video of the machine (empty if none)
#   RENDER_GID        computed: the group render of the machine (empty if none)
#
# Settings:
#   WIZARD_GPU_DEVICES_DIR  /dev: where kfd and dri are looked for
#
# The question proposes what was chosen before or, on a new install, what
# is detected; nvidia only if it is available. nvidia is rejected without
# the NVIDIA Container Toolkit, and rocm and vulkan without the groups
# video and render; a missing kfd or dri is only a warning. The groups are
# read with getent.
#
# Helpers:
#   gpu_detect      prints what the machine has: nvidia, rocm, vulkan or cpu
#   gpu_has_nvidia  nvidia-smi sees a GPU and Docker has the runtime nvidia

wizard_step_title "Aceleración por GPU"

: "${WIZARD_GPU_DEVICES_DIR:=/dev}"

_gpu_settings() {
  if [[ -z "$WIZARD_GPU_DEVICES_DIR" || "$WIZARD_GPU_DEVICES_DIR" == *$'\n'* ]]; then
    wizard_fail "WIZARD_GPU_DEVICES_DIR debe ser la carpeta de los dispositivos (/dev)."
  fi
}

gpu_has_nvidia() {
  local runtimes=""
  command -v nvidia-smi > /dev/null 2>&1 || return 1
  nvidia-smi -L > /dev/null 2>&1 || return 1
  command -v docker > /dev/null 2>&1 || return 1
  runtimes="$(docker info --format '{{json .Runtimes}}' 2> /dev/null)" || return 1
  [[ "$runtimes" == *nvidia* ]]
}

gpu_detect() {
  if gpu_has_nvidia; then
    echo nvidia
  elif [[ -e "$WIZARD_GPU_DEVICES_DIR/kfd" ]]; then
    echo rocm
  elif [[ -e "$WIZARD_GPU_DEVICES_DIR/dri" ]]; then
    echo vulkan
  else
    echo cpu
  fi
}

# The GID of a group of the machine, empty if there is none.
# Arguments: NAME. Outputs: REPLY
_gpu_group() {
  local entry=""
  REPLY=""
  entry="$(getent group "$1" 2> /dev/null)" || return 0
  entry="${entry#*:*:}"
  REPLY="${entry%%:*}"
}

# --validate of the question. Arguments: VALUE
_gpu_valid() {
  local video
  case "$1" in
    nvidia)
      if ! gpu_has_nvidia; then
        echo "no hay nvidia-smi o Docker no tiene el NVIDIA Container Toolkit (runtime «nvidia»): instálalo o elige otra"
        return 1
      fi
      ;;
    rocm | vulkan)
      _gpu_group video
      video="$REPLY"
      _gpu_group render
      if [[ -z "$video" || -z "$REPLY" ]]; then
        echo "faltan los grupos video o render del equipo (¿está instalado el controlador de la GPU?)"
        return 1
      fi
      ;;
  esac
}

_gpu_warn_devices() {
  local dir="$WIZARD_GPU_DEVICES_DIR"
  case "$GPU_ACCELERATION" in
    rocm)
      if [[ ! -e "$dir/kfd" || ! -e "$dir/dri" ]]; then
        wizard_warn "No existe $dir/kfd o $dir/dri: el contenedor no verá la GPU con ROCm."
      fi
      ;;
    vulkan)
      if [[ ! -e "$dir/dri" ]]; then
        wizard_warn "No existe $dir/dri: el contenedor no verá la GPU con Vulkan."
      fi
      ;;
  esac
}

gpu_preflight() {
  _gpu_settings
}

gpu_ask() {
  local proposal
  _gpu_settings
  _GPU_DETECTED="$(gpu_detect)"
  # What was chosen before, if it is still possible; otherwise what there is.
  proposal="$GPU_ACCELERATION"
  if [[ -z "$(wizard_previous GPU_ACCELERATION)" || -z "$proposal" ]] \
    || [[ "$proposal" == nvidia && "$_GPU_DETECTED" != nvidia ]]; then
    proposal="$_GPU_DETECTED"
  fi
  wizard_set GPU_ACCELERATION "$proposal"
  if wizard_is_interactive; then
    wizard_info "En este equipo se detecta: $_GPU_DETECTED."
  fi
  wizard_ask GPU_ACCELERATION --validate _gpu_valid
  _gpu_warn_devices
  _gpu_group video
  wizard_set VIDEO_GID "$REPLY"
  _gpu_group render
  wizard_set RENDER_GID "$REPLY"
}

gpu_summary() {
  local text="$GPU_ACCELERATION"
  if [[ "$GPU_ACCELERATION" != "${_GPU_DETECTED-}" ]]; then
    text+=" (en este equipo se detecta $_GPU_DETECTED)"
  fi
  case "$GPU_ACCELERATION" in
    rocm | vulkan) text+="; grupos video $VIDEO_GID y render $RENDER_GID" ;;
  esac
  wizard_summary_line "Aceleración" "$text"
}

gpu_check() {
  local video render failed=0
  _gpu_settings
  case "$GPU_ACCELERATION" in
    nvidia)
      if ! gpu_has_nvidia; then
        wizard_error "$(wizard_var_name GPU_ACCELERATION) es nvidia y no hay nvidia-smi o Docker no tiene el NVIDIA Container Toolkit."
        failed=1
      fi
      ;;
    rocm | vulkan)
      _gpu_group video
      video="$REPLY"
      _gpu_group render
      render="$REPLY"
      if [[ -z "$video" || -z "$render" ]]; then
        wizard_error "$(wizard_var_name GPU_ACCELERATION) es $GPU_ACCELERATION y faltan los grupos video o render del equipo."
        failed=1
      elif { wizard_role_bound VIDEO_GID && [[ "$VIDEO_GID" != "$video" ]]; } \
        || { wizard_role_bound RENDER_GID && [[ "$RENDER_GID" != "$render" ]]; }; then
        wizard_error "$(wizard_var_name VIDEO_GID) o $(wizard_var_name RENDER_GID) no son los grupos video ($video) y render ($render) del equipo: vuelve a ejecutar ./$(basename -- "$0") gpu."
        failed=1
      fi
      _gpu_warn_devices
      ;;
  esac
  return "$failed"
}
