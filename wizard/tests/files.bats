#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# core/files: wizard_install_file and wizard_path_in_repo.

load test_helper

setup() {
  STEPS="files vars"
  setup_project
  printf 'A=1\n' > .env.schema
  mkdir -p out
  echo "first" > source.txt
}

# A step whose apply runs the given code.
apply_step() {
  { echo 'files_apply() {'; cat; echo '}'; } > setup/files.sh
}

@test "wizard_install_file creates the file with mode 600 by default" {
  apply_step <<'CODE'
wizard_install_file source.txt out/key.pem
CODE
  run ./env.sh --yes
  assert_success
  assert_equal "$(cat out/key.pem)" "first"
  assert_equal "$(stat -c %a out/key.pem)" 600
  assert_equal "$(find out -mindepth 1 | wc -l)" 1
}

@test "wizard_install_file --mode and --group set permissions and group" {
  apply_step <<CODE
wizard_install_file source.txt out/cert.pem --mode 640 --group $(id -gn)
CODE
  run ./env.sh --yes
  assert_success
  assert_equal "$(stat -c '%a %G' out/cert.pem)" "640 $(id -gn)"
}

@test "wizard_install_file replaces by rename and leaves no temporary file" {
  echo "old" > out/cert.pem
  local inode
  inode="$(stat -c %i out/cert.pem)"
  apply_step <<'CODE'
wizard_install_file source.txt out/cert.pem --mode 644
CODE
  run ./env.sh --yes
  assert_success
  assert_equal "$(cat out/cert.pem)" "first"
  [[ "$(stat -c %i out/cert.pem)" != "$inode" ]]
  assert_equal "$(find out -mindepth 1 | wc -l)" 1
}

@test "wizard_install_file does not rewrite a file that already has that content" {
  cp source.txt out/cert.pem
  chmod 600 out/cert.pem
  local inode
  inode="$(stat -c %i out/cert.pem)"
  apply_step <<'CODE'
wizard_install_file source.txt out/cert.pem --mode 640 --backup
CODE
  run ./env.sh --yes
  assert_success
  assert_equal "$(stat -c %i out/cert.pem)" "$inode"
  # Mode is still put right, and nothing was replaced: no copy.
  assert_equal "$(stat -c %a out/cert.pem)" 640
  assert_equal "$(find out -mindepth 1 | wc -l)" 1
}

@test "wizard_install_file --backup keeps dated copies of what it replaces, with rotation" {
  echo "old" > out/cert.pem
  local stamp
  for stamp in 20200101-000001 20200101-000002 20200101-000003; do
    echo "older" > "out/cert.pem.bak.$stamp"
  done
  apply_step <<'CODE'
wizard_install_file source.txt out/cert.pem --backup
CODE
  run ./env.sh --yes
  assert_success
  run bash -c 'ls out/cert.pem.bak.* | sort'
  assert_equal "${#lines[@]}" 3
  assert_equal "${lines[0]}" "out/cert.pem.bak.20200101-000002"
  assert_equal "$(cat "${lines[2]}")" "old"
  assert_equal "$(stat -c %a "${lines[2]}")" 600
}

@test "wizard_install_file is only for the apply and renew phases" {
  cat > setup/files.sh <<'STEP'
files_ask() { wizard_install_file source.txt out/early.txt; }
STEP
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "wizard_install_file solo se puede usar al aplicar o al renovar (paso «files»)."
  [[ ! -e out/early.txt && ! -e .env ]]
}

@test "wizard_install_file reports a missing source, directory or option" {
  apply_step <<'CODE'
wizard_install_file missing.txt out/x
CODE
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "no existe o no se puede leer missing.txt"
  apply_step <<'CODE'
wizard_install_file source.txt no-such-dir/x
CODE
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "no existe el directorio no-such-dir"
  apply_step <<'CODE'
wizard_install_file source.txt out/x --owner root
CODE
  run ./env.sh --yes
  assert_failure 1
  assert_output_contains "opción desconocida: --owner"
  apply_step <<'CODE'
wizard_install_file source.txt
CODE
  run ./env.sh --yes
  assert_failure 1
}

@test "wizard_path_in_repo tells whether a path lies inside the project" {
  mkdir -p sub/dir ../outside
  cat > setup/files.sh <<'STEP'
files_ask() {
  local path
  for path in "$@" sub/dir/key.json ./env.sh "$PWD" "$PWD/not/yet/there" sub/../sub/x; do
    wizard_path_in_repo "$path" && echo "in: $path"
  done
  for path in .. ../outside/key.json /etc/passwd sub/../../outside "${PWD}-sibling/x"; do
    wizard_path_in_repo "$path" || echo "out: $path"
  done
}
STEP
  run ./env.sh --yes
  assert_success
  assert_equal "$(grep -c '^in: ' <<< "$output")" 5
  assert_equal "$(grep -c '^out: ' <<< "$output")" 5
}

@test "wizard_path_in_repo follows symbolic links" {
  mkdir -p ../outside-real
  ln -s ../outside-real link-out
  cat > setup/files.sh <<'STEP'
files_ask() { wizard_path_in_repo link-out/key.json || echo "link leads outside"; }
STEP
  run ./env.sh --yes
  assert_output_contains "link leads outside"
}
