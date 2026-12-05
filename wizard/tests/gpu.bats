#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# Module gpu, with a test folder of devices, a fake nvidia-smi, a fake
# getent and the fake docker. The roles are linked to the names of
# sample-plusvalias/.env.example:41-46.

load test_helper

setup() {
  STEPS="gpu"
  setup_project
  rm -f setup/gpu.sh
  fake_docker
  DEVICES="$BATS_TEST_TMPDIR/dev"
  mkdir -p "$DEVICES"
  export WIZARD_GPU_DEVICES_DIR="$DEVICES"
  # getent: the groups of FAKE_GROUPS ("video:44 render:109").
  cat > "$BATS_TEST_TMPDIR/bin/getent" <<'FAKE'
#!/usr/bin/env bash
for entry in ${FAKE_GROUPS-}; do
  if [[ "$1" == group && "${entry%%:*}" == "$2" ]]; then
    echo "$2:x:${entry#*:}:"
    exit 0
  fi
done
exit 2
FAKE
  chmod +x "$BATS_TEST_TMPDIR/bin/getent"
  export FAKE_GROUPS="video:44 render:109"
  schema <<'SCHEMA'
# --- Modelo ---
# @role=GPU_ACCELERATION
PLUSVALIA_ACELERACION=cpu
# @role=VIDEO_GID
PLUSVALIA_GID_VIDEO=
# @role=RENDER_GID
PLUSVALIA_GID_RENDER=
SCHEMA
}

value_of() { sed -n "s/^$1='\\(.*\\)'\$/\\1/p" .env; }

answers() { printf '%s\n' "$@" > answers.env; }

# A GPU NVIDIA that nvidia-smi sees, and Docker with the runtime nvidia.
nvidia() {
  printf '#!/usr/bin/env bash\necho "GPU 0: NVIDIA L4 (UUID: GPU-0000)"\n' > "$BATS_TEST_TMPDIR/bin/nvidia-smi"
  chmod +x "$BATS_TEST_TMPDIR/bin/nvidia-smi"
  export FAKE_DOCKER_RUNTIMES='{"nvidia":{"path":"nvidia-container-runtime"},"runc":{"path":"runc"}}'
}

detect() { wz '_wizard_steps_load; gpu_detect'; }

@test "gpu_detect returns each case with a test folder of devices" {
  detect
  assert_equal "$output" cpu
  mkdir "$DEVICES/dri"
  detect
  assert_equal "$output" vulkan
  touch "$DEVICES/kfd"
  detect
  assert_equal "$output" rocm
  # nvidia-smi without the runtime of Docker is not enough, nor is the runtime alone.
  printf '#!/usr/bin/env bash\necho "GPU 0: NVIDIA L4"\n' > "$BATS_TEST_TMPDIR/bin/nvidia-smi"
  chmod +x "$BATS_TEST_TMPDIR/bin/nvidia-smi"
  detect
  assert_equal "$output" rocm
  nvidia
  detect
  assert_equal "$output" nvidia
  wz '_wizard_steps_load; gpu_has_nvidia && echo yes'
  assert_equal "$output" yes
  printf '#!/usr/bin/env bash\necho "NVIDIA-SMI has failed" >&2\nexit 9\n' > "$BATS_TEST_TMPDIR/bin/nvidia-smi"
  detect
  assert_equal "$output" rocm
  rm "$BATS_TEST_TMPDIR/bin/nvidia-smi"
  detect
  assert_equal "$output" rocm
}

@test "a new install proposes what is detected; later, what was chosen, unless nvidia is gone" {
  mkdir "$DEVICES/dri"
  type_answers "" "s"
  assert_success
  assert_output_contains "[*] En este equipo se detecta: vulkan."
  assert_output_contains "cpu: sin gráfica · nvidia: CUDA, con el NVIDIA Container Toolkit"
  assert_output_contains "🔹 Elige una opción [4]: "
  assert_output_contains "  Aceleración:      vulkan; grupos video 44 y render 109"
  assert_equal "$(value_of PLUSVALIA_ACELERACION)" vulkan
  assert_equal "$(value_of PLUSVALIA_GID_VIDEO)" 44
  assert_equal "$(value_of PLUSVALIA_GID_RENDER)" 109
  touch "$DEVICES/kfd"
  type_answers "" "s"
  assert_output_contains "En este equipo se detecta: rocm."
  assert_output_contains "🔹 Elige una opción [4]: "
  assert_output_contains "  Aceleración:      vulkan (en este equipo se detecta rocm)"
  sed -i "s/^PLUSVALIA_ACELERACION=.*/PLUSVALIA_ACELERACION='nvidia'/" .env
  type_answers "" "n"
  assert_output_contains "🔹 Elige una opción [3]: "
}

@test "nvidia is rejected without the NVIDIA Container Toolkit, and accepted with it" {
  type_answers "nvidia" "cpu" "s"
  assert_success
  assert_output_contains "No vale: no hay nvidia-smi o Docker no tiene el NVIDIA Container Toolkit (runtime «nvidia»): instálalo o elige otra."
  assert_equal "$(value_of PLUSVALIA_ACELERACION)" cpu
  answers PLUSVALIA_ACELERACION=nvidia
  run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "PLUSVALIA_ACELERACION no hay nvidia-smi o Docker no tiene el NVIDIA Container Toolkit"
  assert_equal "$(value_of PLUSVALIA_ACELERACION)" cpu
  nvidia
  run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of PLUSVALIA_ACELERACION)" nvidia
  run grep -c 'info --format {{json .Runtimes}}' "$FAKE_DOCKER_LOG"
  [[ "$output" -ge 1 ]]
}

@test "rocm and vulkan need the groups video and render; missing devices are only a warning" {
  answers PLUSVALIA_ACELERACION=rocm
  FAKE_GROUPS="video:44" run ./env.sh --answers answers.env
  assert_failure 1
  assert_output_contains "PLUSVALIA_ACELERACION faltan los grupos video o render del equipo (¿está instalado el controlador de la GPU?)"
  [[ ! -e .env ]]
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "No existe $DEVICES/kfd o $DEVICES/dri: el contenedor no verá la GPU con ROCm."
  assert_equal "$(value_of PLUSVALIA_GID_RENDER)" 109
  answers PLUSVALIA_ACELERACION=vulkan
  run ./env.sh --answers answers.env
  assert_success
  assert_output_contains "No existe $DEVICES/dri: el contenedor no verá la GPU con Vulkan."
  mkdir "$DEVICES/dri"
  run ./env.sh --answers answers.env
  assert_success
  refute_output_contains "No existe"
  # cpu also stores the groups, if the machine has them; without them, empty.
  answers PLUSVALIA_ACELERACION=cpu
  FAKE_GROUPS="" run ./env.sh --answers answers.env
  assert_success
  assert_equal "$(value_of PLUSVALIA_GID_VIDEO)" ""
}

@test "check: nvidia without the toolkit, groups that changed, missing groups" {
  mkdir "$DEVICES/dri"
  answers PLUSVALIA_ACELERACION=vulkan
  ./env.sh --answers answers.env > /dev/null
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  FAKE_GROUPS="video:44 render:110" run ./env.sh check
  assert_failure 1
  assert_output_contains "PLUSVALIA_GID_VIDEO o PLUSVALIA_GID_RENDER no son los grupos video (44) y render (110) del equipo: vuelve a ejecutar ./env.sh gpu."
  FAKE_GROUPS="" run ./env.sh check
  assert_failure 1
  assert_output_contains "PLUSVALIA_ACELERACION es vulkan y faltan los grupos video o render del equipo."
  sed -i "s/^PLUSVALIA_ACELERACION=.*/PLUSVALIA_ACELERACION='nvidia'/" .env
  run ./env.sh check
  assert_failure 1
  assert_output_contains "PLUSVALIA_ACELERACION es nvidia y no hay nvidia-smi o Docker no tiene el NVIDIA Container Toolkit."
  nvidia
  run ./env.sh check
  assert_success
}

@test "gpu runs with the tools of A2 and getent; without docker nor nvidia-smi, there is no nvidia" {
  tools_path
  mkdir "$DEVICES/dri"
  ./env.sh example > /dev/null
  nvidia
  rm "$BATS_TEST_TMPDIR/bin/docker"
  answers PLUSVALIA_ACELERACION=vulkan
  PATH="$TOOLS" run ./env.sh --answers answers.env
  assert_success
  refute_output_contains "command not found"
  assert_equal "$(value_of PLUSVALIA_GID_VIDEO)" 44
  PATH="$TOOLS" run ./env.sh check
  assert_success
  wz '_wizard_steps_load; PATH="$1"; gpu_detect'
  PATH="$TOOLS" detect
  assert_equal "$output" vulkan
}
