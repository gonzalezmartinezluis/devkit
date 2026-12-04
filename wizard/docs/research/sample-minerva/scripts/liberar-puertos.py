#!/usr/bin/env python3
# Este archivo es parte del proyecto MinervA Chatbot.
# Repositorio oficial: https://github.com/ctt-gob-es/minervachatbot
#
# MinervA Chatbot se distribuye bajo los términos de la Licencia Pública
# de la Unión Europea (EUPL) v1.2
#
# Consulta el archivo LICENSE en la raíz del proyecto para ver los
# detalles legales completos, o visita:
# https://joinup.ec.europa.eu/collection/eupl/eupl-text-eupl-12

"""Antes de «make run»: deja libres los puertos del entorno de desarrollo (uso: python3 scripts/liberar-puertos.py 8000 8001 …).

Si un puerto lo tiene un proceso de un «make run» anterior que no se paró bien, sube desde él hasta ese «make» (el más
alto de sus antepasados que es «make» con la raíz del repositorio como carpeta de trabajo) y para todo su árbol: el
servidor web y su «php artisan serve» (que, si no, lo volvería a arrancar en el puerto siguiente, el de llm-service),
pero también la cola, el programador y Vite, para que no queden dos a la vez. SIGTERM y, si a los 5 s sigue, SIGKILL
(un vigilante de «uvicorn --reload» que espera a un hijo atascado no atiende a SIGTERM), solo si el pid sigue siendo el
mismo proceso (misma hora de inicio). Si el puerto lo tiene otro programa, o un proceso que no cuelga de ese «make» (un
«artisan serve» lanzado a mano), no lo toca: dice cuál es y termina con error. Solo Linux (lee /proc); en otro sistema
no hace nada."""

from __future__ import annotations

import os
import signal
import sys
import time
from collections import defaultdict
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
ESPERA_TERM = 5.0
ESPERA_KILL = 3.0


def inodos_en_escucha(puerto: int) -> set[str]:
    inodos = set()
    for fichero in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            lineas = Path(fichero).read_text().splitlines()[1:]
        except OSError:
            continue
        for linea in lineas:
            campos = linea.split()
            # 0A = LISTEN
            if len(campos) > 9 and campos[3] == "0A" and int(campos[1].rsplit(":", 1)[1], 16) == puerto:
                inodos.add(campos[9])
    return inodos


def hora_de_inicio(pid: int) -> int | None:
    """Campo 22 de /proc/<pid>/stat (en tics desde el arranque): distingue un proceso de otro que reutilice su pid."""
    try:
        return int(Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[19])
    except (OSError, IndexError, ValueError):
        return None


def leer_procesos() -> dict[int, dict]:
    """pid → padre, hora de inicio, carpeta de trabajo, orden y sockets (solo los procesos que se pueden leer: los del
    usuario)."""
    procesos = {}
    for entrada in Path("/proc").iterdir():
        if not entrada.name.isdigit():
            continue
        pid = int(entrada.name)
        try:
            stat = (entrada / "stat").read_text()
            # El nombre va entre paréntesis y puede llevar espacios: lo de después del último «)»
            resto = stat.rsplit(")", 1)[1].split()
            estado, padre, inicio = resto[0], int(resto[1]), int(resto[19])
            orden = (entrada / "cmdline").read_bytes().split(b"\0")
            orden = [a.decode(errors="replace") for a in orden if a]
        except (OSError, IndexError, ValueError):
            continue
        try:
            cwd = Path(os.readlink(entrada / "cwd").removesuffix(" (deleted)"))
        except OSError:
            cwd = None
        sockets = set()
        try:
            for fd in (entrada / "fd").iterdir():
                try:
                    destino = os.readlink(fd)
                except OSError:
                    continue
                if destino.startswith("socket:["):
                    sockets.add(destino[8:-1])
        except OSError:
            pass
        procesos[pid] = {"padre": padre, "estado": estado, "inicio": inicio, "cwd": cwd, "orden": orden,
                         "sockets": sockets}
    return procesos


def es_make_de_la_raiz(proceso: dict) -> bool:
    return bool(proceso["orden"]) and Path(proceso["orden"][0]).name in ("make", "gmake") and proceso["cwd"] == RAIZ


def make_del_run(pid: int, procesos: dict[int, dict]) -> int | None:
    """El «make» más alto entre los antepasados de pid con la raíz del repositorio como carpeta de trabajo: el
    «make run» (no el «make -j … run-chat …» que lanza) y no la terminal desde la que se lanzó."""
    encontrado, vistos = None, set()
    while pid in procesos and pid not in vistos and pid > 1:
        vistos.add(pid)
        if es_make_de_la_raiz(procesos[pid]):
            encontrado = pid
        pid = procesos[pid]["padre"]
    return encontrado


def descendientes(pid: int, hijos: dict[int, list[int]]) -> set[int]:
    todos, pendientes = set(), [pid]
    while pendientes:
        for h in hijos.get(pendientes.pop(), []):
            if h not in todos:
                todos.add(h)
                pendientes.append(h)
    return todos


def antepasados(pid: int, procesos: dict[int, dict]) -> set[int]:
    vistos = set()
    while pid in procesos and pid not in vistos and pid > 1:
        vistos.add(pid)
        pid = procesos[pid]["padre"]
    return vistos


def vivo(pid: int, inicio: int | None) -> bool:
    """Sigue en marcha y es el mismo proceso (si el pid se ha reutilizado, el que se paraba ya terminó)."""
    try:
        resto = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        estado, ahora = resto[0], int(resto[19])
    except (OSError, IndexError, ValueError):
        return False
    return estado != "Z" and ahora == inicio   # un zombi ya no tiene puertos: solo espera a que su padre lo recoja


def esperar(pids: set[int], segundos: float, inicios: dict[int, int]) -> set[int]:
    limite = time.monotonic() + segundos
    while True:
        quedan = {p for p in pids if vivo(p, inicios.get(p))}
        if not quedan or time.monotonic() >= limite:
            return quedan
        time.sleep(0.1)


def senal(pids: set[int], sig: int, inicios: dict[int, int]) -> None:
    """Solo a los que siguen siendo el mismo proceso: entre la lectura y la señal, un pid puede haberse reutilizado."""
    for pid in pids:
        if hora_de_inicio(pid) != inicios.get(pid):
            continue
        try:
            os.kill(pid, sig)
        except (ProcessLookupError, PermissionError):
            pass


def describir(proceso: dict | None, pid: int | None) -> str:
    if pid is None or proceso is None:
        return "un proceso de otro usuario"
    return f"pid {pid}: {' '.join(proceso['orden'])[:120]}"


def liberar(puertos: list[int]) -> int:
    if not Path("/proc/net/tcp").exists():
        return 0
    procesos = leer_procesos()
    hijos: dict[int, list[int]] = defaultdict(list)
    for pid, p in procesos.items():
        hijos[p["padre"]].append(pid)
    propios = antepasados(os.getpid(), procesos)   # nunca este «make run» ni su terminal
    parar: set[int] = set()
    afectados: list[int] = []
    ajenos: list[str] = []
    for puerto in puertos:
        inodos = inodos_en_escucha(puerto)
        if not inodos:
            continue
        duenos = [pid for pid, p in procesos.items() if p["sockets"] & inodos]
        if not duenos:
            ajenos.append(f"El puerto {puerto} lo tiene {describir(None, None)}.")
        for pid in duenos:
            make = make_del_run(pid, procesos)
            if make is None or make in propios or pid in propios:
                ajenos.append(f"El puerto {puerto} lo tiene otro programa ({describir(procesos[pid], pid)}).")
                continue
            parar |= {make} | descendientes(make, hijos)
            afectados.append(puerto)
    parar -= propios
    if ajenos:
        for m in ajenos:
            print(m + " Ciérralo y vuelve a lanzar «make run».", file=sys.stderr)
        return 1
    if not parar:
        return 0
    print("Se paran procesos de un «make run» anterior que seguían con los puertos " + ", ".join(map(str, sorted(set(afectados)))) + ":",
          file=sys.stderr)
    for pid in sorted(parar):
        print(f"  {describir(procesos.get(pid), pid)}", file=sys.stderr)
    inicios = {pid: procesos[pid]["inicio"] for pid in parar}
    senal(parar, signal.SIGTERM, inicios)
    quedan = esperar(parar, ESPERA_TERM, inicios)
    if quedan:
        senal(quedan, signal.SIGKILL, inicios)
        quedan = esperar(quedan, ESPERA_KILL, inicios)
    ocupados = [p for p in puertos if inodos_en_escucha(p)]
    if quedan or ocupados:
        print("No se han podido liberar los puertos " + ", ".join(map(str, ocupados or puertos)) +
              ": revisa «ss -ltnp» y para esos procesos a mano.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    try:
        lista = [int(a) for a in sys.argv[1:]]
    except ValueError:
        print("Uso: python3 scripts/liberar-puertos.py PUERTO…", file=sys.stderr)
        sys.exit(2)
    sys.exit(liberar(lista))
