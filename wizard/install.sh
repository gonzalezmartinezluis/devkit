#!/usr/bin/env bash
# SPDX-License-Identifier: EUPL-1.2
#
# Copies wizard into a project: <project>/vendor/wizard/, with VERSION,
# LICENSE and MANIFEST.sha256. The first time it also leaves a starting
# env.sh, .env.schema and setup/. It never overwrites a file of the project.
#
# Usage: wizard/install.sh <project-directory>
set -Eeuo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

fail() {
  echo "[!] $*" >&2
  exit 1
}

if [[ $# -ne 1 || "$1" == -h || "$1" == --help ]]; then
  echo "Uso: $(basename "$0") <directorio-del-proyecto>" >&2
  exit 2
fi
project="$1"
[[ -d "$project" ]] || fail "No existe el directorio $project."
project="$(cd "$project" && pwd)"

license=""
for candidate in "$here/../LICENSE" "$here/LICENSE"; do
  if [[ -f "$candidate" ]]; then
    license="$candidate"
    break
  fi
done
[[ -n "$license" ]] || fail "No se encuentra LICENSE junto a wizard: no se instala una copia sin su licencia."

IFS= read -r new_version < "$here/VERSION" || true
[[ -n "$new_version" ]] || fail "$here/VERSION está vacío."
target="$project/vendor/wizard"
old_version=""
if [[ -f "$target/VERSION" ]]; then
  IFS= read -r old_version < "$target/VERSION" || true
fi

# The new copy is built aside and swapped in, so that a failure halfway
# leaves the project with the copy it had.
stage="$project/vendor/.wizard.new.$$"
previous="$project/vendor/.wizard.old.$$"
trap 'rm -rf -- "$stage" "$previous"' EXIT
mkdir -p "$project/vendor"
rm -rf -- "$stage"
mkdir "$stage"
cp -R "$here/lib/." "$stage/"
rm -f -- "$stage/modules/.gitkeep"
cp "$here/VERSION" "$stage/VERSION"
cp "$license" "$stage/LICENSE"

# MANIFEST.sha256: what sha256sum prints, with paths relative to
# vendor/wizard/ and sorted, so that every project with the same version of
# wizard has the same manifest.
(
  cd "$stage"
  shopt -s globstar dotglob nullglob
  files=()
  for path in **/*; do
    if [[ -f "$path" ]]; then
      files+=("$path")
    fi
  done
  printf '%s\n' "${files[@]}" | LC_ALL=C sort | while IFS= read -r path; do
    sha256sum -- "$path"
  done > MANIFEST.sha256
)
chmod -R u=rwX,go=rX -- "$stage"

if [[ -d "$target" ]]; then
  mv -- "$target" "$previous"
fi
mv -- "$stage" "$target"
rm -rf -- "$previous"

created=()
if [[ ! -e "$project/env.sh" ]]; then
  cp "$here/templates/project/env.sh" "$project/env.sh"
  chmod +x "$project/env.sh"
  created+=("env.sh")
fi
if [[ ! -e "$project/.env.schema" ]]; then
  cp "$here/templates/project/.env.schema" "$project/.env.schema"
  created+=(".env.schema")
fi
if [[ ! -e "$project/setup" ]]; then
  mkdir "$project/setup"
  cp "$here/templates/project/setup/four-eyes.sh" "$project/setup/four-eyes.sh"
  created+=("setup/four-eyes.sh")
fi

if [[ -z "$old_version" ]]; then
  echo "✅ wizard $new_version instalado en $target."
elif [[ "$old_version" == "$new_version" ]]; then
  echo "✅ wizard $new_version: copia renovada en $target (misma versión)."
else
  echo "✅ wizard actualizado en $target: $old_version → $new_version."
  echo
  echo "Cambios desde $old_version (CHANGELOG.md):"
  echo
  printing=0
  while IFS= read -r line; do
    if [[ "$line" == "## ["* ]]; then
      if [[ "$line" == "## [$old_version]"* ]]; then
        break
      fi
      printing=1
    fi
    if (( printing )); then
      printf '  %s\n' "$line"
    fi
  done < "$here/CHANGELOG.md"
fi
if (( ${#created[@]} > 0 )); then
  echo "Ficheros de partida creados: ${created[*]}."
  echo "Siguiente: edita .env.schema y env.sh, y ejecuta ./env.sh example y ./env.sh check."
  echo "Para el README del proyecto: $here/templates/project/README.snippet.md"
fi
