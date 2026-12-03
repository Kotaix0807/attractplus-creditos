# Librería `arcade.h` — Plan de implementación

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Un `arcade.h` de un solo fichero para que estudiantes de C usen el panel de la cabina, con simulador en su PC, y una lista «juegos de alumnos» en la cabina que los compila a mano y los lanza a pantalla completa.

**Architecture:** `arcade.h` = núcleo común (estado de `player1`/`player2`, flanco de `arcade_pressed`, diferencia de luces, registro de eventos) + un «motor» por plataforma detrás de cuatro funciones internas (`arcade__abrir/leer/luz/cerrar`). Motores: cabina (`-DARCADE_CABINA`: evdev + FIFO), Linux escritorio (X11 por `dlopen`), Windows (Win32 por `LoadLibrary`), y uno de prueba (`-DARCADE_PRUEBA`) que inyectan los tests. En la cabina, un guion (`alumnos/compilar.sh`) valida y compila carpetas y escribe la romlist; un lanzador (`alumnos/lanzar.sh`) pone la pantalla a punto y ejecuta.

**Tech Stack:** C99 (gcc, MinGW, MSVC, clang), Xlib/Win32 cargadas en ejecución, Linux evdev, bash, Attract-Mode Plus (romlist + emulador `.cfg`), Openbox (corre en la cabina: `openbox --config-file ~/.config/GAop.xml`).

**Spec:** `docs/superpowers/specs/2026-12-03-libreria-arcade-design.md`

## Global Constraints

- El alumno escribe **cero** `#ifdef` y **cero** opciones de enlazado: `gcc main.c` (más su Allegro/SDL) tiene que bastar en Linux ≥2022 (glibc ≥ 2.34) y en Windows con MinGW o MSVC.
- `arcade.h` es **un único fichero** con todo el código; se incluye en **un solo** `.c` (avisarlo en su cabecera).
- C99 aceptado por gcc, clang y MSVC: nada de VLAs obligatorios, `__attribute__`, `pthread` ni extensiones GNU fuera de `#ifdef __GNUC__`.
- La librería **no** crea ni toca la ventana del juego.
- API pública exacta: `controller player1, player2;` (campos `button[6]`, `light[6]` `unsigned char`, `connected`, `up`, `down`, `left`, `right`, `start`); `int arcade_init(int opciones)`; `int arcade_update(void)`; `int arcade_pressed(const controller *j, int control)`; `void arcade_close(void)`; constantes `A`..`F` = 0..5, `ARCADE_UP`=6, `ARCADE_DOWN`=7, `ARCADE_LEFT`=8, `ARCADE_RIGHT`=9, `ARCADE_START`=10, `ARCADE_VENTANA`=1.
- Teclado del simulador: P1 palanca W A S D, A B C = J K L, D E F = U I O, START = 1; P2 palanca flechas, A B C = numérico 1 2 3, D E F = numérico 4 5 6, START = 2; Esc = salir. Variable `ARCADE_VENTANA=1` abre la ventana sin recompilar.
- Cabina: FIFO `~/.attract/arduino_fifo`, protocolo `[` / `P<canal>,<valor>` / `]` (ver `docs/minijuegos.md`); botón de salir = canal 0; Xinmotek buscados por nombre en `/proc/bus/input/devices`, sin `EVIOCGRAB`.
- Juegos de la cabina: carpetas en `~/shared/roms/alumnos/<carpeta>/`, compiladas a mano por ssh; sin monedero (el relé sólo se abre con `mame`/`hypseus`: no tocarlo).
- `arduino/moneyBank.py` es de Eloy: cambios mínimos y **hablados con él antes**. Instalar paquetes en la cabina (`pacman`, `sudo`) también se le pregunta antes.
- Ficheros nuevos en `alumnos/`. `minijuegos/arcade.h` (boceto de Eloy) no se toca.
- Push sólo a `mio`; stagear por ruta; commits con `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. `juego.txt` escrito en Windows (CRLF, BOM UTF-8, o acentos en Latin-1) → se lee igual que uno limpio; el título sale con sus acentos o, si no es UTF-8, se convierte, nunca con basura ni con `\r` al final. (Test en Task 6.)
2. El demonio de luces caído o el FIFO ausente en la cabina → el juego corre sin luces, sin colgarse ni ralentizarse. (Test en Task 5.)
3. El juego del alumno se cuelga o muere sin `arcade_close()` → el panel no se queda reclamado ni con luces encendidas. (Paso en Task 5, con `moneyBank.py`.)
4. Sin `DISPLAY` o sin X11 en el Linux del alumno → `arcade_init(ARCADE_VENTANA)` sigue sin ventana y avisa por `stderr`; el teclado no funciona pero el programa no revienta. (Test en Task 2.)
5. El Xinmotek no está (cabina sin panel o desenchufado) → `connected = 0` en los dos, el juego arranca, y sigue pudiéndose cerrar desde el frontend/ssh. (Test en Task 5.)

---

### Task 1: Núcleo de `arcade.h` con motor de prueba

**Files:**
- Create: `alumnos/arcade.h`
- Create: `alumnos/pruebas/prueba_nucleo.c`
- Create: `alumnos/pruebas/correr.sh`

**Interfaces:**
- Produces (internas, las implementa cada motor; en `#ifdef ARCADE_PRUEBA` las define el test):
  - `typedef struct { int boton[2][6]; int arriba[2], abajo[2], izq[2], der[2], start[2]; int conectado[2]; int salir; } arcade__crudo;`
  - `static int  arcade__abrir(int opciones);` → 1 si arrancó
  - `static void arcade__leer(arcade__crudo *c);`
  - `static void arcade__luz(int jugador, int boton, unsigned char valor);` (jugador 0/1; sólo se llama con valores que cambiaron)
  - `static void arcade__cerrar(void);`
  - `static void arcade__evento(const char *texto);` (núcleo → registro: ventana o `stderr`)
- Produces (públicas): las de Global Constraints.

- [ ] **Step 1: Write the failing test** `alumnos/pruebas/prueba_nucleo.c` con `#define ARCADE_PRUEBA` antes de `#include "../arcade.h"`; el test define las cuatro funciones de motor sobre un `arcade__crudo` global y un registro de llamadas a `arcade__luz`. Casos con `assert`:
  - `pressed_solo_primer_frame`: botón A de P1 a 1 durante 3 updates → `arcade_pressed(&player1, A)` = 1, 0, 0; `player1.button[A]` = 1, 1, 1; soltar y volver a pulsar → 1 otra vez.
  - `pressed_palanca_y_start`: `arriba[0]=1` → `player1.up == 1` y `arcade_pressed(&player1, ARCADE_UP) == 1`; igual `ARCADE_START`.
  - `luz_solo_si_cambia`: `player1.light[B]=200` → un update llama `arcade__luz(0,1,200)` una vez; otro update sin cambios → ninguna llamada.
  - `salir_devuelve_cero`: `salir=1` → `arcade_update() == 0`.
  - `evento_conexion`: `conectado[1]` 0→1 → `arcade__evento` recibe un texto que contiene `"P2"` y `"conectado"`; 1→0 → `"desconectado"`.
  - `evento_boton`: pulsar A de P1 con `light[A]=255` → texto con `"P1"`, `"A"`, `"255"`.
  - `close_apaga_luces`: luces encendidas → `arcade_close()` llama `arcade__luz(j,b,0)` para cada una ≠0 y luego `arcade__cerrar()`.
- [ ] **Step 2:** `alumnos/pruebas/correr.sh` compila con `gcc -std=c99 -Wall -Wextra -Werror` y ejecuta; correrlo. Expected: falla al compilar (no existe `arcade.h`).
- [ ] **Step 3: Implement** el núcleo en `alumnos/arcade.h`: cabecera con modo de uso (copiar, `#include`, un solo `.c`, tabla de teclas), declaraciones públicas, y `arcade_update` = `arcade__leer` → copiar a `player1/2` guardando el estado anterior para `arcade_pressed` → eventos → diferencias de `light` contra la última enviada → `!salir`. Bloque `#if defined(ARCADE_PRUEBA) / #elif defined(ARCADE_CABINA) / #elif defined(_WIN32) / #else` con los motores vacíos que las tareas siguientes rellenan (los no implementados: `#error` con mensaje claro).
- [ ] **Step 4:** `bash alumnos/pruebas/correr.sh` → `ok` en los 7 casos. Compilar además el núcleo con `clang -std=c99 -Wall -Wextra -Werror -pedantic`.
- [ ] **Step 5: Commit** `alumnos/arcade.h alumnos/pruebas/`.

### Task 2: Motor Linux de escritorio — teclado

**Files:**
- Modify: `alumnos/arcade.h` (rama `#else` de Linux sin `ARCADE_CABINA`)
- Create: `alumnos/pruebas/teclado_x11.sh`, `alumnos/pruebas/eco.c` (programa que imprime el estado de los controles en cada cambio)

**Interfaces:**
- Consumes: las cuatro funciones de motor de Task 1.
- Produces: `static void *arcade__x11` (handle de `dlopen("libX11.so.6")`) y los punteros a `XOpenDisplay`, `XQueryKeymap`, `XKeysymToKeycode`, que reutiliza Task 3.

- [ ] **Step 1: Write the failing test** `teclado_x11.sh`: compila `eco.c` con `gcc eco.c -o eco` (**sin** `-lX11`), lo lanza bajo `xvfb-run`, inyecta con XTEST (Python `ctypes` sobre `libXtst`, como el diagnóstico del aviso de salida en CLAUDE.md) `w`, `j`, `KP_1`, `Escape`, y comprueba en la salida: `P1 up=1`, `P1 A=1`, `P2 A=1` y que el programa terminó con código 0 tras Esc. Segundo caso: sin `DISPLAY` → arranca, escribe un aviso en `stderr` y termina limpio con `timeout`.
- [ ] **Step 2:** correrlo → falla (motor sin implementar).
- [ ] **Step 3: Implement** el motor: `dlopen`/`dlsym` de las tres funciones, mapa de teclas de Global Constraints por `XKeysymToKeycode`, `XQueryKeymap` en cada `arcade__leer`; los dos jugadores siempre `conectado=1` si hay X. Sin X: aviso una vez y todo a 0.
- [ ] **Step 4:** `teclado_x11.sh` en verde y `correr.sh` (Task 1) sigue en verde. Comprobar que `nm`/`ldd eco` no muestra `libX11` enlazada.
- [ ] **Step 5: Commit.**

### Task 3: Ventana flotante en Linux (X11, en un hilo)

**Files:**
- Modify: `alumnos/arcade.h`
- Create: `alumnos/pruebas/ventana_x11.sh`

**Interfaces:**
- Consumes: el handle X11 de Task 2; `arcade__evento` de Task 1.
- Produces: `static void arcade__ventana_abrir(void)`, `static void arcade__ventana_cerrar(void)`, `static void arcade__ventana_log(const char *texto)` (la usa `arcade__evento` cuando hay ventana). Mismos nombres los implementa Task 4 en Windows.

- [ ] **Step 1: Write the failing test** `ventana_x11.sh`: `eco` con `ARCADE_VENTANA=1` bajo Xvfb; poner `light[A]=255` en P1 (añadir a `eco.c` un modo que encienda A al pulsarlo), inyectar `j` y `d`, capturar con `xwd -root` → `ffmpeg` a PNG, y comprobar: existe una segunda ventana con título que contiene `arcade` (`xwininfo -root -tree`), y el registro muestra la línea del botón A con brillo 255 (leer también con un modo `ARCADE_LOG=fichero` que duplica el registro a un fichero, para no depender de OCR). Mirar la captura a ojo una vez (botón encendido, palanca desplazada, texto legible).
- [ ] **Step 2:** correrlo → falla.
- [ ] **Step 3: Implement**: hilo con `pthread_create` cargado por `dlsym(RTLD_DEFAULT)` (glibc ≥ 2.34 lo trae en libc: sin `-lpthread`); `XInitThreads` antes de nada; la ventana usa su **propia** conexión a X; dibuja los dos paneles (palanca + 6 botones con gris→color según `light`) y las últimas ~8 líneas del registro; refresco ~30 Hz; no pide el foco (`WM_HINTS` input = False). El estado se pasa al hilo con una copia protegida por un mutex.
- [ ] **Step 4:** `ventana_x11.sh` y las pruebas anteriores en verde.
- [ ] **Step 5: Commit.**

### Task 4: Motor Windows — teclado y ventana Win32

**Files:**
- Modify: `alumnos/arcade.h` (rama `_WIN32`)
- Create: `alumnos/pruebas/windows.sh`

**Interfaces:**
- Consumes: núcleo (Task 1); los nombres `arcade__ventana_*` de Task 3.

- [ ] **Step 1:** Preguntar a Eloy si se puede instalar `mingw-w64` en este portátil (`sudo apt install mingw-w64`); Wine ya está. Si no, esta tarea se queda en compilación cruzada imposible y se le dice.
- [ ] **Step 2: Write the failing test** `windows.sh`: compila `eco.c` con `x86_64-w64-mingw32-gcc -std=c99 -Wall -Werror eco.c -o eco.exe` (**sin** `-lgdi32` ni `-luser32` extra) y lo ejecuta con `wine` bajo `xvfb-run` inyectando teclas por XTEST como en Task 2; mismas comprobaciones (`P1 up=1`, `P1 A=1`, Esc sale) y, con `ARCADE_VENTANA=1`, que aparece la ventana y el registro (`ARCADE_LOG`) tiene la línea del botón A.
- [ ] **Step 3:** correrlo → falla.
- [ ] **Step 4: Implement**: teclado con `GetAsyncKeyState` (`user32`, que MinGW y MSVC enlazan por defecto); la ventana con funciones de `gdi32` resueltas por `LoadLibraryA`/`GetProcAddress`; hilo con `CreateThread`; `#pragma comment(lib, ...)` no hace falta. Mismo dibujo que Task 3.
- [ ] **Step 5:** `windows.sh` en verde; anotar en el commit que **MSVC no está probado** y hace falta compilarlo una vez en un Windows con Visual Studio.
- [ ] **Step 6: Commit.**

### Task 5: Motor de la cabina — panel real y luces

**Files:**
- Modify: `alumnos/arcade.h` (rama `ARCADE_CABINA`)
- Modify (hablado con Eloy): `arduino/moneyBank.py` (`minigameAlive()` / `livingProcess`)
- Create: `alumnos/pruebas/cabina_falsa.sh`

**Interfaces:**
- Consumes: núcleo (Task 1).

- [ ] **Step 1: Medir en la cabina** (con Eloy delante, frontend congelado como en la medición de monedas del 2026-12-02): qué `eventN` y qué código evdev es cada botón, la palanca (¿ejes `ABS_X/Y` o botones?) y START de cada jugador, y el botón de salir. Apuntar la tabla en la cabecera de la rama de cabina y en `docs/alumnos.md`.
- [ ] **Step 2: Write the failing test** `cabina_falsa.sh`: crear dispositivos virtuales con `uinput` (Python, nombre «Xinmotek Dual Controller») que emitan los códigos medidos, y un FIFO falso con `ARCADE_FIFO=/tmp/...` (variable sólo para pruebas). Casos: pulsar A de P1 → `P1 A=1`; `light[A]=255` → el FIFO recibe `[` y luego `P<canal de A en MAPA_BOTONES>,255`; botón de salir → `arcade_update()` devuelve 0 y el FIFO recibe `P...,0` de las luces encendidas y `]`; **sin FIFO** → el juego corre igual (Review Focus 2); **sin Xinmotek** → `connected=0` en los dos y no revienta (Review Focus 5).
- [ ] **Step 3:** correrlo en la cabina → falla.
- [ ] **Step 4: Implement**: buscar los dos Xinmotek en `/proc/bus/input/devices`, leer con `O_NONBLOCK` sin `EVIOCGRAB`, asignar P1/P2 por la tabla medida; luces por el FIFO con `O_NONBLOCK` (si no abre o está lleno, se ignora, como `minijuegos/main.c`); mapa de canales copiado de `MAPA_BOTONES`/`MAPA_BOTONES_P2`; canal 0 para el botón de salir.
- [ ] **Step 5: `moneyBank.py`** (Review Focus 3): proponer a Eloy el cambio mínimo para que un juego de alumno cuente como minijuego vivo (p. ej. que `livingProcess` acepte también los procesos lanzados desde `~/shared/roms/alumnos/`, o un nombre fijo para el ejecutable). Comprobar: matar el juego con `kill -9` → `moneyBank.py` suelta el panel y vuelve la atracción.
- [ ] **Step 6:** `cabina_falsa.sh` en verde en la cabina, y prueba con el panel real: pulsar cada botón, ver su luz.
- [ ] **Step 7: Commit** (respaldo `*.antes_alumnos` de todo lo que se despliegue).

### Task 6: La lista «juegos de alumnos» en la cabina

**Files:**
- Create: `alumnos/compilar.sh`, `alumnos/lanzar.sh`, `config/cabina/alumnos.cfg` (emulador de AM+), `alumnos/pruebas/compilar.sh` (prueba), `alumnos/pruebas/carpetas/` (fixtures)
- Modify: el `displays.cfg` de la cabina (con AM+ parado: se reescribe al salir) — nuevo display «Juegos de alumnos» con la lista `alumnos`

**Interfaces:**
- Consumes: `alumnos/arcade.h` (se copia junto al compilado, o se pasa con `-I`).
- Produces: `~/shared/frontends/attract/romlists/alumnos.txt` en formato romlist de AM+ (cabecera `#Name;Title;Emulator;CloneOf;Year;Manufacturer;Category;Players;...`): `Name` = carpeta, `Title` = nombre, `Emulator` = `alumnos`, `Manufacturer` = autores, `Extra` = descripción (decisión del plan: escribir la romlist directamente es más simple que `import_extras`). Ejecutable compilado: `<carpeta>/.arcade/juego`.

`juego.txt` (formato decidido por este plan; lo escribe un alumno a mano):

```
nombre: Mi Juego
autores: Ana Pérez, Juan Soto
descripcion: Esquiva los asteroides.
```

- [ ] **Step 1: Write the failing test** `alumnos/pruebas/compilar.sh` sobre fixtures: `bueno_allegro/` y `bueno_sdl2/` (compilan y salen en la romlist con sus tres campos); `sin_arcade/` (falta `#include "arcade.h"` → fuera, reporte con la regla 0); `dos_main/` (otro `.c` con `main` → fuera, nombra el fichero); `con_zip/` (sólo un `.zip` → fuera, «viene comprimida»); `basura/` (trae `.exe`, `.dll`, `.git/` → compila igual, los ignora); `mayusculas/` (pide `"Fondo.png"`, existe `fondo.png` → el reporte avisa del fichero y la línea); `juego_windows/` con `juego.txt` en CRLF + BOM y otro en Latin-1 → títulos correctos en la romlist (Review Focus 1); un `;` en la descripción no rompe la romlist.
- [ ] **Step 2:** correrlo → falla.
- [ ] **Step 3: Implement** `compilar.sh [directorio]`: por carpeta, validar reglas 0-5 del spec, detectar Allegro5 (`allegro5/`) o SDL2 (`SDL2/`) por los `#include` y enlazar con `pkg-config` (`allegro-5 allegro_image-5 allegro_font-5 allegro_ttf-5 allegro_primitives-5 allegro_audio-5 allegro_acodec-5` / `sdl2 SDL2_image SDL2_ttf SDL2_mixer`), compilar `*.c` de la carpeta con `-DARCADE_CABINA -I<dir de arcade.h>`, reescribir la romlist entera y terminar con un resumen (`N compilados, M fuera`, y por cada uno fuera: carpeta, regla, fichero).
- [ ] **Step 4: Implement** `lanzar.sh <carpeta>` (lo usa `alumnos.cfg` como `executable`, con `args [name]`): `cd` a la carpeta y lanzar `.arcade/juego` **a pantalla completa**. Investigar primero en la cabina con un juego Allegro y otro SDL2 de 800x600, y elegir: (a) regla de Openbox `<fullscreen>yes</fullscreen>` para su clase de ventana, si el juego escala solo; (b) poner la salida al modo `xrandr` más cercano al tamaño de la ventana y devolver 1024x768 al salir (en un CRT es lo más fiel); (c) si nada vale, centrar sobre negro. Contarle a Eloy qué salió y por qué. El juego tiene que quedar delante del frontend y con el foco.
- [ ] **Step 5:** Preguntar a Eloy antes de `sudo pacman -S allegro` en la cabina (SDL2 y sus complementos ya están: `sdl2 2.32.10`, `sdl2_image`, `sdl2_ttf`, `sdl2_mixer`). Instalar `alumnos.cfg`, el display y la carpeta `~/shared/roms/alumnos/` (respaldo de `displays.cfg` como `displays.cfg.antes_alumnos`).
- [ ] **Step 6:** prueba en la cabina de punta a punta: copiar `bueno_allegro` y `bueno_sdl2`, `compilar.sh`, reiniciar AM+, elegir el juego en el display nuevo, jugarlo con el panel (luces incluidas), salir con el botón de salir, y comprobar que el monedero **no** se abrió (`~/.attract/monedero_switch` sigue en 0, el relé no hace clic).
- [ ] **Step 7: Commit.**

### Task 7: Juego de ejemplo y documentación

**Files:**
- Create: `alumnos/ejemplo/` (carpeta de entrega válida: `juego.txt`, `main.c` con Allegro5 que mueve un cuadrado con la palanca y enciende el botón pulsado)
- Create: `docs/alumnos.md` (para Eloy: cómo agregar un juego a la cabina, la tabla de botones medida, cómo se prueba)
- Create: `alumnos/LEEME.md` (para estudiantes: copiar `arcade.h`, el ejemplo mínimo, las teclas, `ARCADE_VENTANA=1`, y las 6 reglas de entrega con un ejemplo de carpeta)
- Modify: `CLAUDE.md` (sección corta con el porqué de las decisiones y enlace a `docs/alumnos.md`), `docs/README.md`, `docs/ESTRUCTURA.md`

- [ ] **Step 1:** el ejemplo pasa `alumnos/compilar.sh` sin avisos y corre en Linux de escritorio con `ARCADE_VENTANA=1` (captura bajo Xvfb) y en Windows bajo Wine.
- [ ] **Step 2:** escribir los tres documentos; `LEEME.md` en lenguaje de primer año, sin jerga de Linux.
- [ ] **Step 3: Commit.**
