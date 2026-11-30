#!/usr/bin/env python3
"""Registros (logs) de la cabina, para la pagina pi/web/registros.html.

Cada fuente sabe leerse (las ultimas N lineas) y, si tiene sentido, limpiarse.
monedas.log NO esta aqui a proposito: son los ingresos, no un registro de errores.
"""

import collections
import glob
import os

from comun import ATTRACT, F_AUDITORIA, RAIZ_REPO, auditar, ejecutar

DIR_ARDUINO = os.path.join(RAIZ_REPO, "arduino")   # moneyBank.py escribe aqui sus log*.txt
F_MINIJUEGOS = os.path.join(ATTRACT, "minijuegos.log")


def _journal(args, n):
    rc, out, err = ejecutar(["journalctl", "--no-pager", "-o", "short-iso",
                             "-n", str(n)] + args, timeout=15)
    return out if rc == 0 else "no pude leer el registro: %s" % (err or rc)


def _cola(ruta, n):
    try:
        with open(ruta, encoding="utf-8", errors="replace") as f:
            return "".join(collections.deque(f, maxlen=n))
    except FileNotFoundError:
        return ""


def _ficheros_monedero():
    # logAAAA-MM-DD_HH:MM:SS.txt: el nombre ordena por fecha. Uno por arranque.
    return sorted(glob.glob(os.path.join(DIR_ARDUINO, "log*.txt")))


def _errores_monedero(n):
    # Las ultimas n lineas repartidas entre los ficheros mas nuevos, con su nombre.
    lineas = []
    for ruta in reversed(_ficheros_monedero()):
        trozo = [l for l in _cola(ruta, n).splitlines() if l.strip()]
        if trozo:
            lineas = ["== %s" % os.path.basename(ruta)] + trozo + lineas
        if len(lineas) >= n:
            break
    return "\n".join(lineas[-n:]) + "\n" if lineas else ""


def _limpiar_monedero():
    # Se queda el mas nuevo: puede ser el que esta escribiendo el demonio.
    viejos = _ficheros_monedero()[:-1]
    for ruta in viejos:
        try:
            os.remove(ruta)
        except OSError:
            pass
    return "%d ficheros viejos borrados" % len(viejos)


def _vaciar(ruta):
    def limpiar():
        try:
            open(ruta, "w").close()
        except OSError as e:
            return "no pude vaciarlo: %s" % e
        return "vaciado"
    return limpiar


def _limpiar_journal():
    # Se conserva la ultima semana; lo anterior se borra (sistema y usuario).
    ejecutar(["sudo", "-n", "journalctl", "--vacuum-time=7d"], timeout=60)
    ejecutar(["journalctl", "--user", "--vacuum-time=7d"], timeout=60)
    return "conservada la ultima semana"


def _bytes(rutas):
    return sum(os.path.getsize(r) for r in rutas if os.path.exists(r))


def _bytes_journal():
    rc, out, _ = ejecutar(["journalctl", "--disk-usage"], timeout=10)
    return out.strip() if rc == 0 else None


# id -> (titulo, leer(n), limpiar() o None, tamano() -> bytes o texto)
FUENTES = {
    "monedero": ("Demonio del monedero (lo que manda a la placa)",
                 lambda n: _journal(["--user", "-u", "monedero"], n),
                 None, lambda: None),
    "monedero_errores": ("Errores del monedero (ficheros de arduino/)",
                         _errores_monedero, _limpiar_monedero,
                         lambda: _bytes(_ficheros_monedero())),
    "panel": ("Panel web",
              lambda n: _journal(["--user", "-u", "panel"], n),
              None, lambda: None),
    "sistema": ("Sistema: avisos y errores de este arranque",
                lambda n: _journal(["-b", "-p", "warning"], n),
                _limpiar_journal, _bytes_journal),
    "auditoria": ("Acciones hechas desde el panel",
                  lambda n: _cola(F_AUDITORIA, n), _vaciar(F_AUDITORIA),
                  lambda: _bytes([F_AUDITORIA])),
    "minijuegos": ("Minijuegos de luces",
                   lambda n: _cola(F_MINIJUEGOS, n), _vaciar(F_MINIJUEGOS),
                   lambda: _bytes([F_MINIJUEGOS])),
}


def lista():
    return [{"id": k, "titulo": t, "limpiable": limpiar is not None, "tamano": tam()}
            for k, (t, _, limpiar, tam) in FUENTES.items()]


def leer(fuente, n):
    if fuente not in FUENTES:
        return {"ok": False, "error": "fuente desconocida"}
    return {"ok": True, "texto": FUENTES[fuente][1](n)}


def limpiar(fuente):
    f = FUENTES.get(fuente)
    if not f or f[2] is None:
        return {"ok": False, "error": "esa fuente no se puede limpiar"}
    nota = f[2]()
    auditar("limpiar_registro", "%s: %s" % (fuente, nota))
    return {"ok": True, "nota": nota}


if __name__ == "__main__":
    # Comprobacion rapida sin Flask: python3 registros.py
    for f in lista():
        print(f["id"], f["tamano"], "limpiable" if f["limpiable"] else "")
    assert limpiar("panel")["ok"] is False          # sin limpieza
    assert leer("nada", 5)["ok"] is False
    print("ok")
