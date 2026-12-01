# Cómo está organizado esto

Mapa del proyecto: qué hay en cada sitio, quién lee qué, y las trampas que ya
nos han mordido. Para el **por qué** de cada decisión, `CLAUDE.md`.

Regla de oro: **hay cuatro sitios distintos con código, y sólo dos están bajo
git.** Si algo «no se aplica», casi siempre es que tocaste una copia que no es
la que corre.

---

## Los cuatro sitios

| Sitio | Qué hay | ¿Git? |
|---|---|---|
| `~/Dev/arcade/attractplus/` | El frontend (código de AM+) + lo nuestro en Squirrel y Python | **sí** |
| `~/Dev/arcade/attractplus/creditos/` | Todo lo de MAME, en Lua, y las pruebas | **sí**, en el mismo repo |
| `~/Dev/arcade/groovymame_src/` | El emulador, con un parche de 22 líneas | el parche, en `parches/` |
| `~/snap/arduino/85/Arduino/Arcade/` | El firmware del contador físico | copia en `arduino/` |

En `arduino/` va todo lo del Arduino: `Arcade.ino` (el firmware: LEDs de los
botones por el PCA9685 y relé de aceptar monedas en el pin 2) y `moneyBank.py`
(el demonio único que lo alimenta por el puerto serie, ver la tabla de abajo).
Los sketches viejos (`cabina.ino` con el display de 7 segmentos, `moneyBank/`)
y el banco de pruebas `sandbox.py` se quitaron; están en el historial de git.

Y un quinto que **no es código pero manda más que el código**:

| `~/.attract/` | La instalación de verdad de la cabina | no |

---

## El flujo, en una imagen

```
   chauchera                                   monedas de verdad
       │                                              │
       v                                              v
  ┌──────────┐   ~/.attract/creditos.txt   ┌────────────────────┐
  │   AM+    │ ─────────────────────────>  │  GroovyMAME        │
  │ frontend │                             │  + creditos.lua    │
  └──────────┘                             └────────────────────┘
       │                                              │
       │ (monedero, hoy APAGADO)                      │ arranque tapado
       v                                              │ cerrojo de la moneda
  arduino/moneyBank.py ─> puerto serie ─> Arduino               │ aviso al salir
```

**Hoy la cabina va a monedas de verdad**: el plugin de créditos está
desactivado y el monedero compartido **quitado de `master`** (2026-11-30). El
sistema del monedero entero sigue en las ramas `monedero-frontend` (frontend) y
`creditos-monedero-frontend` (MAME).

---

## `~/Dev/arcade/attractplus/` — el frontend

Es el código fuente de Attract-Mode Plus. Lo nuestro es esto:

| Fichero | Qué hace |
|---|---|
| `CLAUDE.md` | La memoria del proyecto: decisiones, mediciones y trampas. Única documentación que sigue en la raíz, porque es lo que Claude Code carga como instrucciones |
| `docs/` | **Toda la demás documentación** (2026-09-13): `ESTRUCTURA.md` (este fichero), `lua.md`/`sh.md`/`py.md` (cada script explicado a fondo), `direcciones-ram.md` (cómo se localizan las direcciones de RAM de créditos y puntajes), `README.md` (índice) y los informes (`puntajes.md`, `INFORME-CREDITOS-NVRAM.md`) |
| `config/plugins/Creditos.nut` | El monedero del frontend. **Desactivado y huérfano**: nadie lee ya `creditos.txt`. Candidato a podar |
| `config/plugins/Arranque.nut` | Menú en la cabina para ajustar la carga de cada juego |
| `arduino/moneyBank.py` | Demonio único del Arduino: manda por el puerto serie el estado del relé del monedero (`M0`/`M1`, de `monedero_switch`) y los LEDs del panel (`botones_juego`, `aviso_led`). Corre como `monedero.service` |
| `panel/` | El **panel web de control remoto** (teléfono/PC por Tailscale, entrando por la Pi). Backend de Claude; la GUI la hace Eloy en `pi/web/` (la sirve la Pi). `servidor.py` (Flask, API JSON: sólo las rutas que usan las páginas), `estado.py`, `acciones.py`, `monedas.py`, `botones.py`, `registros.py` (logs para la página de registros), `frontend.sh` (supervisor del FE). Corre como `panel.service`. Contrato en `docs/panel.md` |
| `instalar.sh` | Instalador guiado con whiptail: dependencias, compilación, configuración, artes |
| `cabina.sh` | Arranca el frontend en el CRT y devuelve el escritorio al salir |
| `pantalla.py` | Cambia la disposición de monitores (bajo Wayland, `xrandr` no manda) |
| `patron.py` | Patrón de ajuste del CRT: geometría y si resuelve líneas de 1 px |
| `parches/groovymame-guardar-ajustes-video.patch` | Que MAME guarde `keepaspect` y el escalado del menú Video Options |
| `parches/compilar-en-arch.sh` | Compila GroovyMAME parcheado en GroovyArcade, sin tocar el del sistema |
| `config/cabina/crt-real.json` | Shader crt-geom ajustado para una pantalla que ya es CRT |
| `src/scraper_general.cpp` | Parcheado: usa el scraper de MAME y no thegamesdb |

Compilar (unos 2 minutos):

```bash
cd ~/Dev/arcade/attractplus && PATH=/usr/lib/ccache:$PATH mold -run make -j10
```

### ⚠️ Los plugins Y LOS LAYOUTS hay que COPIARLOS

El que corre **no** es el del repo, es el de `~/.attract/plugins/`. Editar el
repo y no copiar es la forma más rápida de volverse loco:

```bash
cp ~/Dev/arcade/attractplus/config/plugins/*.nut ~/.attract/plugins/
```

Para comprobar si están desincronizados:

```bash
for f in Creditos.nut Arranque.nut; do
  diff -q ~/Dev/arcade/attractplus/config/plugins/$f ~/.attract/plugins/$f || echo "  ^ $f desincronizado"
done
```

**Y lo mismo vale para `layouts/`**, que es donde muerde de verdad. Medido en la
cabina el 2026-09-12: `~/.attract/layouts/Arcade-UMAG/layout.nut` y el del repo
son **inodos distintos**, o sea dos ficheros, no un enlace. Un arreglo commiteado
en el layout **no se ve en pantalla** hasta que se copia.

```bash
diff -rq config/layouts/Arcade-UMAG ~/.attract/layouts/Arcade-UMAG
```

### Qué se aplica con un `git pull` en la cabina y qué NO

Esto es lo que hay que tener claro después de pullear allí, porque la mitad del
repo surte efecto y la otra mitad no, y nada lo avisa:

| pieza | de dónde la lee la cabina | ¿basta el pull? |
|---|---|---|
| `creditos/*.lua`, `arranque.dat`, `creditos.dat` | **del repo**, por ruta absoluta | **sí** |
| `videos.sh`, `grabar.sh`, `video_comun.sh` | del repo, se lanzan a mano | **sí** |
| `config/layouts/*`, `config/plugins/*`, `config/cabina/*` | de la copia en `~/.attract/` | **NO**, hay que copiar |

La primera fila se apoya en el `.cfg` del emulador, y conviene saber por qué
funciona: sus `args` apuntan al fichero del repo con ruta absoluta.

```
args  "[romfilename]" -autoboot_script /home/arcade/attractplus-creditos/creditos/creditos.lua -autoboot_delay 0
```

Si algún día eso pasara a apuntar a una copia, el pull dejaría de aplicar
también a `creditos.lua` y el síntoma sería justo el de los layouts: arreglas
algo, lo subes, lo pulleas y la cabina sigue igual.

**Lo que sí despliega es `instalar.sh`** (tarea `config`), y conviene saber
exactamente cuánto, porque no trata a todos igual:

| | qué hace | ¿pisa lo que haya? |
|---|---|---|
| `config/plugins/*.nut` | `cp` en bucle (`instalar.sh:756`) | **sí** |
| `config/layouts/Arcade-UMAG` | `rm -rf` y `cp -r` (`:759`) | **sí, entero** |
| `config/modules/` | `cp -r` (`:763`) | **sí** |
| `config/cabina/displays.cfg` | `copiar_si_falta` (`:777`) | **NO** |

O sea que para el layout y los plugins **sí hay vía automática**: volver a pasar
la tarea `config` del instalador. Lo que no la tiene es **`displays.cfg`**, el
único fichero protegido por `copiar_si_falta()` (`:747`, «ya existe, no lo
toco»). Eso es deliberado —ahí vive qué listas y qué layout usa cada display, y
pisarlo dejaría la cabina arrancando con otra cara— pero significa que la
plantilla del repo sólo sirve para una instalación nueva, y que un cambio como
un `global_filter` hay que aplicarlo a mano.

Y con `displays.cfg` y `attract.cfg` hay un tercer nivel: **AM+ los reescribe al
salir**. Ahí no sólo no llega el pull; si los editas con el frontend abierto, el
cambio se pierde al cerrarlo. Se tocan con AM+ parado.

> **Corregido el 2026-09-12, el mismo día que se escribió.** Este documento dijo
> primero que `instalar.sh` tampoco actualizaba plugins ni layouts. **Es falso**:
> `copiar_si_falta()` existe, pero se usa para **un solo fichero**, `displays.cfg`.
> Lo di por general tras leer la función y no dónde se llamaba — que es
> exactamente el error contra el que este proyecto lleva avisando: comprobar la
> pieza y no su uso.

**Cuidado al sincronizar a mano.** El arreglo del ancho del layout (2026-09-12)
se aplicó con un `sed` sobre la copia viva en vez de copiar el fichero del repo:
el valor quedó bien, pero el comentario que explicaba *por qué* 456 y no 436 se
quedó sólo en el repo, y los dos ficheros divergieron. Copiar entero es más
seguro que parchear — y si hay que parchear, mejor volver a copiar después.

---

## `creditos/` — todo lo de MAME

`creditos.lua` es el que arranca (lo lanza el emulador con `-autoboot_script`) y
carga a los demás con `dofile`.

| Fichero | Qué hace |
|---|---|
| `creditos.lua` | El orquestador: monta los módulos y los llama en orden cada frame (`por_frame`) |
| `config.lua` | Las variables `GA_*` y los ajustes de `arranque.dat`, ya resueltos |
| `ajustes.lua` | Lee `arranque.dat` (los ajustes por juego) |
| `entradas.lua` | Buscar y leer botones; el pulsador con antirrebote |
| `ficheros.lua` | Los ficheros de `~/.attract` (relé, display, LEDs, `monedas.log`, `panel_cmd`, `juego_actual`) |
| `precio.lua` | La tarifa de este arranque (por juego, global, 1C/1C, free play por DIP) |
| `tarifa.lua` | Entiende el DIP de tarifa (1 moneda = N créditos) |
| `freeplay.lua` | El free play juego a juego: las tablas y las cinco vías |
| `arranque.lua` | El arranque tapado (negro, turbo) y `nvram=0` |
| `cerrojo.lua` | Cierra el botón de moneda mientras la placa arranca o está llena |
| `aviso.lua` | El cuadro de «dejas créditos dentro» al salir |
| `memoria.lua` | Lee y escribe los créditos en la RAM del juego (BCD, copias…) |
| `panel.lua` | Las órdenes del panel web y el joystick virtual |
| `grabar.lua` | Grabar vídeo (sólo con `GA_GRABAR` / `GA_GRABAR_TECLA`) |
| `pantalla.lua` | Lo que se pinta encima del juego |
| `comun.sh` | Trozos que comparten los scripts `.sh`. No se ejecuta: se carga con `.` |

Dónde tocar para cambiar cada cosa: la tabla «Quiero cambiar X» al principio
de `docs/lua.md`.

### Los dos ficheros de datos

| | Qué es | Quién lo edita |
|---|---|---|
| `arranque.dat` | Velocidad y segundos de carga **por juego** | tú, a mano o desde la cabina |
| `creditos.dat` | Dónde guarda cada juego sus créditos en la RAM | `buscar_creditos.sh` (escribe `creditos.dat.nuevo`; se funde a mano) |

**Son cosas distintas y no dependen una de otra.** `creditos.dat` sólo hace
falta para el barrido de créditos y para `auto=1`.

### Herramientas de una sola pasada

| Herramienta | Qué hace |
|---|---|
| `arte.sh` | Baja marquesina, captura, flyer y rueda de un juego |
| `videos.sh` | Graba con el emulador un vídeo de muestra de cada juego |
| `buscar_creditos.sh` | Encuentra la dirección de los créditos ejecutando el juego |
| `poner_1c1c.sh` | Deja el DIP de tarifa en 1 moneda = 1 crédito |
| `importar_cheats.py` | Saca direcciones de la colección de cheats de MAME |

### Las rutas no se suponen: se le preguntan a MAME

`comun.sh` tiene `rompath_de()`, y **todos** los scripts que lanzan el emulador
la usan. Antes cada uno suponía `/usr/share/games/mame/roms`, que sólo existe en
Debian y derivados: en Arch no está y en GroovyArcade es `~/shared/roms/mame`.

Dos trampas que trae dentro, y las dos muerden:

- **El rompath son VARIAS rutas separadas por `;`**, no una. En esta máquina MAME
  declara tres, y las roms de verdad están en la tercera. Quedarse con la primera
  que exista encuentra 11 juegos en vez de 112. Se pasan todas y busca MAME.
- **`-showconfig` devuelve el valor CRUDO del `.ini`**, así que puede traer un
  `$HOME` literal. MAME sabe expandirlo, pero nosotros comprobamos los
  directorios, así que hay que expandirlo también aquí.

`ROMPATH=` del entorno sigue mandando sobre todo.

---

## `~/Dev/arcade/groovymame_src/` — el emulador

Compilado desde fuente, con **un parche de 22 líneas en dos ficheros**, sin
commitear (`git diff` para verlo):

- `src/frontend/mame/ui/info.cpp` — sin avisos de emulación imperfecta
- `src/frontend/mame/ui/ui.cpp` — sin pantalla de avisos y sin los mensajes de
  carga (`Initializing...`, `Loading Machine (N%)`)

Recompilar:

```bash
cd ~/Dev/arcade/groovymame_src && PATH=/usr/lib/ccache:$PATH mold -run make -j10 NOWERROR=1 USE_QTDEBUG=0
```

---

## `~/.attract/` — la instalación de verdad

**Aquí es donde la cabina lee todo.** Y lo importante:

> ⚠️ **AM+ reescribe estos ficheros al salir.** Edítalos con AM+ **cerrado** o
> te los machaca.

| Fichero | Qué manda ahí | Trampa conocida |
|---|---|---|
| `config/attract.cfg` | Teclas del frontend (`input_map`) | Asignar una tecla a un plugin **se la quita** al menú. Así se perdió Tab |
| `config/plugins.cfg` | Ajustes de cada plugin, incluida su tecla | Un valor guardado aquí **manda sobre** el valor por defecto del `.nut` |
| `emulators/groovymame.cfg` | Cómo se lanza MAME | Aquí van `-autoboot_script` y `-autoboot_delay 0` |
| `plugins/*.nut` | Los plugins **que de verdad corren** | Copias, no enlaces: hay que sincronizar |
| `romlists/groovymame.txt` | La lista de juegos | La regenera AM+ |
| `scraper/groovymame/…` | Marquesinas, capturas, flyers y ruedas | AM+ mira aquí solo, sin configurar rutas. Para un clon, el arte va con el nombre del **padre** |
| `creditos.txt` | El monedero compartido | Ya no lo lee nadie en `master` (sólo el plugin huérfano) |
| `monedero_switch`, `aviso_led`, `botones_juego` | Estado para el Arduino (relé, LEDs) | Los escribe `creditos.lua`, los lee `moneyBank.py` |
| `creditos_juego` | Créditos dentro del juego en marcha | Lo escribe `creditos.lua`, lo lee el panel |
| `puntajes.json` | Puntajes descifrados | Lo escribe `puntajes.py`; lo lee el panel |
| `panel_cmd` | Buzón de órdenes del panel a MAME (`insertar N`, `salir`) | Lo lee y vacía `creditos.lua` por-frame (renombra antes de leer) |
| `monedas.log` | Registro de monedas (ingresos) | Append; lo agrega el panel. `monedas × $100` |
| `juego_actual`, `mantenimiento`, `panel_auditoria.log`, `panel_secret` | Estado del panel | `juego_actual` = set+título; `mantenimiento` = centinela que para el FE |

Las copias `*.antes*` son respaldos de cuando algo se rompió. Se pueden borrar.

### Y fuera de ahí

| Fichero | Qué manda ahí |
|---|---|
| `~/.mame/cfg/<juego>.cfg` | Mapeos y DIP por juego. Un mapeo propio de la moneda **impide** que el cerrojo funcione |
| `~/.mame/nvram/<juego>/nvram` | La memoria del juego. Algunos guardan **créditos** ahí: `nvram=0` en `arranque.dat` |

---

## Instalar en otra máquina

```bash
git clone https://github.com/Kotaix0807/attractplus-creditos.git
cd attractplus-creditos && ./instalar.sh
```

`instalar.sh` crea `~/.attract`, copia plugins, layout, módulos y configuración,
y **sustituye las rutas absolutas** por las de esa máquina (el emulador, las
roms y el repo de créditos se detectan solos, o se pasan por entorno:
`MAME=… ROMS=… CREDITOS=… ./instalar.sh`).

Luego dice lo que falta: compilar el frontend, aplicar el parche del emulador
(`parches/groovymame-sin-avisos.patch`), construir la romlist y generar artes y
vídeos.

**Lo que NO lleva el repo, a propósito:**

| | por qué |
|---|---|
| Artes y vídeos (40 MB) | se regeneran en ~10 minutos con `--scrape-art` y `videos.sh`, y sólo necesitan las roms |
| El binario de AM+ | se compila |
| Las roms | no son nuestras |

**Lo que respeta si ya existe**: `config/attract.cfg` (ahí están tus teclas) y
`config/displays.cfg`. Lo demás lo reescribe, guardando `*.antes_instalar`.

**Probado en un `HOME` vacío**, no leído: instala, construye la romlist y AM+
arranca con el layout, los logos y la lista sin un solo error. Esa prueba
destapó que faltaba copiar `modules/` — sin él el layout revienta con un
`the index 'FadeArt' does not exist` que no dice nada del módulo que falta.

## Las pruebas

```bash
cd creditos/pruebas
./correr.sh          # sin emulador ni frontend (segundos); incluye globales.sh
./aviso_mame.sh      # dentro de MAME de verdad, con ~/.attract aislado (minutos)
```

`correr.sh` es la que se pasa siempre; los `prueba_*.lua` (`prueba_pulsador`,
`prueba_aviso`, `prueba_memoria`, `prueba_cerrojo`…) prueban los módulos que no
hablan con MAME, y `globales.sh` caza globales no previstas (un módulo cargado
con `dofile` no ve las `GA_*` del script de autoboot). `aviso_mame.sh`, cuando
se toca el comportamiento dentro del emulador. `integracion.sh` (AM+ +
monedero) se borró con el monedero.

Para trastear con Squirrel sin arrancar AM+: `./sqhost juega.nut`.

---

## Las ramas

| Rama | Qué es |
|---|---|
| `master` | Lo que corre hoy: monedas de verdad |
| `monedero-frontend` | El sistema completo del monedero (frontend), por si se retoma |
| `creditos-monedero-frontend` | Su parte de MAME (`monedero.lua`, `GA_MONEDERO`…) |

Están en los **dos** repos y hay que moverlas juntas.

---

## Lo que hay que bajar aparte

Dos colecciones de terceros que el repo **no lleva** (licencia distinta, se
actualizan solas, y pesan). Sin ellas el resto funciona; sólo se pierden las
herramientas que dependen de cada una:

| | Qué es | Quién la usa | Dónde dejarla |
|---|---|---|---|
| [hi2txt-xml](https://github.com/GreatStoneEx/hi2txt-xml) (GPL-2) | ~3.100 XML con la estructura interna de la tabla de puntuaciones | `puntajes.py` | su carpeta `src/main/db`; `hi2txt.py` la busca en varios sitios (`buscar_db()`). En la cabina está en `~/.mame/hi2txt/db` |
| Colección de cheats de Pugsy | `cheat.7z`, direcciones de créditos de miles de juegos | `importar_cheats.py` | donde sea; se le pasa como argumento |

La de Pugsy hay que bajarla **a mano**: el sitio devuelve 403 a las descargas
automáticas (Cloudflare).


## Cinco trampas que ya nos costaron caro

1. **Editas el repo y no la copia instalada.** Los plugins corren desde
   `~/.attract/plugins/` y los layouts desde `~/.attract/layouts/`. **Un
   `git pull` en la cabina NO los actualiza**: son copias, no enlaces. Ver
   «Qué se aplica con un `git pull` en la cabina y qué NO».
2. **AM+ reescribe su configuración al salir.** Tócala con AM+ cerrado.
3. **Un valor guardado en `plugins.cfg` manda sobre el defecto del `.nut`.**
   Cambiar el defecto en el código no cambia nada si ya hay un valor guardado.
4. **Asignar una tecla a un plugin se la quita a quien la tuviera.** Así se
   perdió el Tab del menú.
5. **`segundos=0` en `arranque.dat` desactiva también la velocidad**, porque la
   velocidad se aplica *durante* esa ventana.
