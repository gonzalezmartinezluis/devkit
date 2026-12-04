#!/usr/bin/env bash
# make scan-images: análisis de vulnerabilidades conocidas de las imágenes de la plataforma con Trivy
# (Apache-2.0), al cerrar versión y fuera de make ci. Cada imagen se exporta con «docker save» y Trivy la lee del
# fichero: sin acceso al socket de Docker. Trivy solo descarga su base de vulnerabilidades (sin documentos ni datos),
# que guarda en ~/.cache/plusvalia-trivy entre ejecuciones. Trivy corre sin root, sin capacidades y con raíz de
# solo lectura.
#   → local/salidas/vulnerabilidades/: <imagen>.json (informe de Trivy) y resumen.txt (cifras y altas y críticas)
set -euo pipefail
cd "$(dirname "$0")/.."

# Por resumen (sha256): el de la etiqueta 0.76.2 el 30/11/2026. Nunca de la 0.69.4 a la 0.69.6
TRIVY=aquasec/trivy:0.76.2@sha256:8f6bb947dbc528902e11f2f5be52f7b519f6a39d5d148f41166f2040499768fb
SALIDA=local/salidas/vulnerabilidades
CACHE="$HOME/.cache/plusvalia-trivy"
mkdir -p "$SALIDA" "$CACHE"
# Las imágenes exportadas ocupan varios GB (la de Ollama con ROCm, la que más): en disco, no en /tmp
TMP=$(mktemp -d "$HOME/.cache/plusvalia-trivy-imagenes.XXXXXX")
trap 'rm -f "$TMP"/*.tar; rmdir "$TMP"' EXIT

# Las imágenes que ejecuta compose (con el COMPOSE_FILE de .env: la aceleración elegida), sin repetir
mapfile -t IMAGENES < <(docker compose config --images | sort -u)

for imagen in "${IMAGENES[@]}"; do
  docker image inspect "$imagen" >/dev/null 2>&1 || { echo "falta la imagen $imagen: make up"; exit 2; }
  nombre=$(echo "$imagen" | tr '/:' '__')
  echo "· $imagen"
  docker save -o "$TMP/$nombre.tar" "$imagen"
  docker run --rm --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
    --user "$(id -u):$(id -g)" -v "$CACHE:/cache" -v "$TMP:/imagenes:ro" "$TRIVY" \
    image --cache-dir /cache --quiet --scanners vuln --format json --input "/imagenes/$nombre.tar" > "$SALIDA/$nombre.json"
  rm -f "$TMP/$nombre.tar"
done

python3 - "$SALIDA" "$TRIVY" "${IMAGENES[@]}" > "$SALIDA/resumen.txt" <<'PY'
import datetime, json, sys
from pathlib import Path

salida, trivy, imagenes = Path(sys.argv[1]), sys.argv[2], sys.argv[3:]
NIVELES = ["CRITICAL", "HIGH", "MEDIUM", "LOW", "UNKNOWN"]
print(f"Vulnerabilidades conocidas de las imágenes ({trivy}, {datetime.date.today():%d/%m/%Y})\n")
total = dict.fromkeys(NIVELES, 0)
detalle = []
total_arreglables = 0
for imagen in imagenes:
    informe = json.loads((salida / (imagen.replace("/", "_").replace(":", "_") + ".json")).read_text())
    cuenta = dict.fromkeys(NIVELES, 0)
    arreglables = 0
    for r in informe.get("Results") or []:
        for v in r.get("Vulnerabilities") or []:
            nivel = v.get("Severity", "UNKNOWN")
            cuenta[nivel] = cuenta.get(nivel, 0) + 1
            if nivel in ("CRITICAL", "HIGH"):
                arreglo = v.get("FixedVersion") or "sin corrección publicada"
                arreglables += bool(v.get("FixedVersion"))
                detalle.append(f"  {imagen}  {nivel:8}  {v['VulnerabilityID']}  {v.get('PkgName')} "
                               f"{v.get('InstalledVersion')} → {arreglo}")
    for n in NIVELES:
        total[n] += cuenta[n]
    total_arreglables += arreglables
    print(f"{imagen:45} " + "  ".join(f"{n.lower()} {cuenta[n]}" for n in NIVELES)
          + f"  (críticas y altas con corrección: {arreglables})")
print(f"\n{'total':45} " + "  ".join(f"{n.lower()} {total[n]}" for n in NIVELES)
      + f"  (críticas y altas con corrección: {total_arreglables})")
print("\nCríticas y altas:" if detalle else "\nNinguna crítica ni alta.")
print("\n".join(sorted(detalle)))
PY
head -20 "$SALIDA/resumen.txt"
echo "→ $SALIDA/resumen.txt"
