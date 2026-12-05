#!/usr/bin/env bats
# SPDX-License-Identifier: EUPL-1.2
#
# install.sh: the copy in vendor/wizard/, its manifest and the starting
# files of a project (A17).

load test_helper

# install.sh takes LICENSE from the root of the monorepo: the test works on
# a copy of wizard/ with a licence next to it.
setup() {
  REPO="$BATS_TEST_TMPDIR/repo"
  PROJECT="$BATS_TEST_TMPDIR/acme"
  mkdir -p "$REPO" "$PROJECT"
  cp -r "$WIZARD_ROOT" "$REPO/wizard"
  echo "Texto de la licencia" > "$REPO/LICENSE"
  INSTALL="$REPO/wizard/install.sh"
  local name
  for name in "${!WIZARD_@}"; do
    case "$name" in
      WIZARD_ROOT | WIZARD_LIB) ;;
      *) unset "$name" ;;
    esac
  done
  cd "$PROJECT" || return 1
}

@test "install: copies lib/ with VERSION, LICENSE and the manifest" {
  run "$INSTALL" "$PROJECT"
  assert_success
  assert_output_contains "wizard $(cat "$WIZARD_ROOT/VERSION") instalado en $PROJECT/vendor/wizard."
  [[ -f vendor/wizard/wizard.sh && -f vendor/wizard/core/schema.sh && -d vendor/wizard/modules ]]
  assert_equal "$(cat vendor/wizard/VERSION)" "$(cat "$WIZARD_ROOT/VERSION")"
  assert_equal "$(cat vendor/wizard/LICENSE)" "Texto de la licencia"
  [[ ! -e vendor/wizard/modules/.gitkeep ]]
  # Only lib/ is copied: no tests, docs or templates.
  [[ ! -e vendor/wizard/tests && ! -e vendor/wizard/docs && ! -e vendor/wizard/install.sh ]]
  run find vendor -name '.wizard.*'
  assert_equal "$output" ""
}

@test "install: the manifest is what sha256sum prints, complete, sorted and relative" {
  "$INSTALL" "$PROJECT" > /dev/null
  cd vendor/wizard
  run sha256sum --check --quiet MANIFEST.sha256
  assert_success
  assert_equal "$(cut -c 67- MANIFEST.sha256)" "$(find . -type f ! -name MANIFEST.sha256 -printf '%P\n' | LC_ALL=C sort)"
  run grep -c 'MANIFEST.sha256\|^[0-9a-f]\{64\}  \./' MANIFEST.sha256
  assert_equal "$output" 0
  grep -q '  LICENSE$' MANIFEST.sha256
  grep -q '  VERSION$' MANIFEST.sha256
}

@test "install: two installations of the same version give the same manifest" {
  "$INSTALL" "$PROJECT" > /dev/null
  mkdir ../other
  "$INSTALL" ../other > /dev/null
  cmp vendor/wizard/MANIFEST.sha256 ../other/vendor/wizard/MANIFEST.sha256
}

@test "install: a new project gets a starting env.sh, .env.schema and setup/ that work" {
  run "$INSTALL" "$PROJECT"
  assert_success
  assert_output_contains "Ficheros de partida creados: env.sh .env.schema setup/four-eyes.sh."
  [[ -x env.sh ]]
  run ./env.sh version
  assert_success
  assert_output_contains "La copia de wizard coincide con su manifiesto."
  ./env.sh example > /dev/null
  run ./env.sh check
  assert_success
  run ./env.sh --yes
  assert_success
  run ./env.sh check
  assert_success
  run ./env.sh help
  [[ "$output" =~ four-eyes\ +Aprobación:\ cuatro\ ojos ]]
}

@test "install: never overwrites a file of the project" {
  echo "my env.sh" > env.sh
  echo "MY=schema" > .env.schema
  mkdir setup
  echo "mine" > setup/mine.sh
  run "$INSTALL" "$PROJECT"
  assert_success
  refute_output_contains "Ficheros de partida creados"
  assert_equal "$(cat env.sh)" "my env.sh"
  assert_equal "$(cat .env.schema)" "MY=schema"
  assert_equal "$(ls setup)" "mine.sh"
}

@test "install: updating replaces the whole copy and shows versions and changes" {
  "$INSTALL" "$PROJECT" > /dev/null
  echo "stale" > vendor/wizard/core/removed-in-new-version.sh
  echo "0.0.9" > vendor/wizard/VERSION
  cat > "$REPO/wizard/CHANGELOG.md" <<'CHANGELOG'
# Changelog

## [9.9.9] - 2099-01-01

### Añadido

- Cosa nueva de la 9.9.9.

## [0.5.0] - 2098-01-01

- Cosa de la 0.5.0.

## [0.0.9] - 2097-01-01

- Cosa ya instalada.
CHANGELOG
  echo "9.9.9" > "$REPO/wizard/VERSION"
  run "$INSTALL" "$PROJECT"
  assert_success
  assert_output_contains "wizard actualizado en $PROJECT/vendor/wizard: 0.0.9 → 9.9.9."
  assert_output_contains "Cosa nueva de la 9.9.9."
  assert_output_contains "Cosa de la 0.5.0."
  refute_output_contains "Cosa ya instalada."
  [[ ! -e vendor/wizard/core/removed-in-new-version.sh ]]
  assert_equal "$(cat vendor/wizard/VERSION)" "9.9.9"
  run ./env.sh version
  assert_output_contains "wizard 9.9.9"
  assert_output_contains "coincide con su manifiesto"
}

@test "install: reinstalling the same version says so" {
  "$INSTALL" "$PROJECT" > /dev/null
  run "$INSTALL" "$PROJECT"
  assert_success
  assert_output_contains "copia renovada"
  assert_output_contains "misma versión"
}

@test "install: usage and failures" {
  run "$INSTALL"
  assert_failure 2
  assert_output_contains "Uso: install.sh <directorio-del-proyecto>"
  run "$INSTALL" "$PROJECT/no-such-dir"
  assert_failure 1
  assert_output_contains "No existe el directorio"
  rm "$REPO/LICENSE"
  run "$INSTALL" "$PROJECT"
  assert_failure 1
  assert_output_contains "No se encuentra LICENSE"
  [[ ! -e vendor/wizard ]]
}

@test "install: a relative project path works from anywhere" {
  cd "$BATS_TEST_TMPDIR"
  run "$INSTALL" acme
  assert_success
  [[ -f acme/vendor/wizard/wizard.sh ]]
}
