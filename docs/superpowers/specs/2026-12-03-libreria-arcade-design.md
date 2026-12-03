# Librería `arcade.h`: juegos de estudiantes en la cabina

Diseño acordado con Eloy el 2026-12-03. Lo marcado **(decisión de Claude)** no
lo decidió Eloy: es una propuesta técnica que él vio y no objetó, y puede
cambiarse.

## Para qué es

Eloy enseña C a estudiantes de ingeniería, que hacen juegos como proyecto de
curso. La idea es que esos juegos **corran en la cabina** (GroovyArcade, Arch
Linux, con su panel de botones y luces). Para eso hace falta una librería
mínima que les dé el control de la cabina sin que tengan que saber nada de
Linux, de `/dev/input` ni de cómo llegan las luces a la Raspberry Pi.

El público es gente que **está aprendiendo C**: cualquier cosa que tengan que
configurar, enlazar o entender del sistema es un sitio donde se van a trabar.
La simplicidad no es un adorno, es el requisito principal.

## Objetivos

- Un único fichero `arcade.h` que el alumno copia junto a su `main.c` y usa con
  `#include "arcade.h"`. Nada más que instalar ni configurar.
- El **mismo código** del alumno corre en su computador (Windows o Linux) y en
  la cabina, sin cambiar una línea.
- **Llevar el juego a la cabina es voluntario** (decisión de Eloy): es un
  desafío para el que quiere más nota. Esos juegos los agrega Eloy a mano, uno
  a uno. Por eso `arcade.h` es **obligatorio** en los juegos de la cabina: los
  juegos de años anteriores (que leen el teclado por Allegro o SDL) no se
  adaptan, y no hay traductor de panel a teclas.
- En su computador, el teclado hace de panel, y opcionalmente una ventana
  flotante le muestra el panel simulado.
- En la cabina, una lista de juegos de alumnos aparte en el frontend, sin
  monedero, generada a partir de carpetas entregadas con un formato fijo.

## No-objetivos

- La librería **no dibuja ni gestiona la ventana del juego**. El alumno dibuja
  con Allegro5 o SDL2, como ya hace.
- No hay créditos ni monedas: estos juegos son gratis.
- No hay soporte para macOS (los alumnos usan Windows y algunos Linux).
- Linux de escritorio: sólo distros de 2022 en adelante (glibc ≥ 2.34, donde
  `dlopen` no pide `-ldl`). Decidido con Eloy.
- Nada de compilar ni importar solo: ni servicio que vigile carpetas ni botón
  en el panel web.
- No se compila nada en el momento de elegir un juego en la cabina.

## Anti-objetivos (fracasaría aunque funcione)

- Que el alumno tenga que escribir `#ifdef`, añadir opciones de enlazado
  (`-lgdi32`, `-lX11`…) o tocar las opciones de su IDE para usar la librería.
- Que la librería choque con el SDL2 o el Allegro5 del alumno (dos dueños de la
  ventana, de los eventos o del joystick).
- Que un juego de alumno abra la ranura del monedero y se trague monedas.
- Que un visitante de la cabina vea un error de compilación o espere a que algo
  compile.

## La API (para el alumno)

```c
#include "arcade.h"

int main(void) {
    arcade_init(ARCADE_VENTANA);       // o arcade_init(0): sin ventana flotante
    while (arcade_update()) {          // lee todo; devuelve 0 cuando hay que salir
        if (arcade_pressed(&player1, A))   disparar();     // solo el primer frame
        if (player1.button[B])             cargar();       // mientras esté apretado
        if (player1.up)                    y--;
        player1.light[A] = 255;                            // 0..255
        /* ...dibujar con Allegro5 o SDL2... */
    }
    arcade_close();                    // apaga las luces y cierra la ventana
}
```

Parte del boceto que Eloy ya tenía en `minijuegos/arcade.h` (struct
`controller`, `player1`/`player2`, botones `A`..`F`):

- `player1`, `player2`: `button[6]`, `light[6]` (0..255), `connected`, y además
  `up`, `down`, `left`, `right`, `start`.
- `arcade_pressed(&jugador, control)`: verdadero **solo en el primer frame** de
  la pulsación. Vale para `A`..`F`, la palanca y START (constantes para los
  controles que no son botones, p. ej. `ARCADE_UP`, `ARCADE_START`; nombres a
  elegir por el constructor). Lo pidió Eloy para que los alumnos no tengan que
  guardar el estado anterior.
- `light[i]`: el alumno solo asigna. `arcade_update()` lo manda al panel, y
  **sólo lo que cambió**.
- Salir: el botón de salir de la cabina, y Esc en el PC, hacen que
  `arcade_update()` devuelva 0. El alumno no programa nada para poder salir.
- Distribución de botones de cada jugador (del boceto de Eloy):

  ```
      _     (A) (B) (C)
     (_)
            (D) (E) (F)
  ```

## Entrega de la librería

- **Un único `arcade.h`** con todo el código dentro (decisión de Eloy: sus
  alumnos casi siempre hacen un solo `main.c`). La cabecera del fichero avisa:
  incluirlo en **un solo** `.c`.
- C99 que acepten **gcc/MinGW (Code::Blocks, Dev-C++, VS Code), Visual Studio
  (MSVC) y Clang**: los alumnos usan una mezcla y no se les puede imponer uno.
- **Sin opciones de enlazado** en ningún sistema (decisión de Claude): lo que
  la ventana necesite de Windows (GDI…) se carga en ejecución con
  `LoadLibrary`/`GetProcAddress`; en Linux, lo mismo con `dlopen` para X11.
  Hilos con la API del sistema (`CreateThread` en Windows; en Linux, lo que no
  obligue a añadir `-lpthread` en los gcc actuales).

## Tres modos dentro de `arcade.h`

El `#ifdef` existe, pero **sólo dentro de `arcade.h`**; el alumno nunca lo ve.

| | se elige | botones | luces | ventana flotante |
|---|---|---|---|---|
| **Cabina** | al compilar, con `-DARCADE_CABINA` (lo pone el guion de la cabina) | panel real, Xinmotek por `/dev/input` | FIFO hacia la Pi | nunca |
| **Windows** | al compilar, `_WIN32` | teclado con `GetAsyncKeyState` | sólo en la ventana | Win32 propia, en un hilo |
| **Linux de escritorio** | al compilar, Linux sin la marca | teclado con X11 (`XQueryKeymap`) | sólo en la ventana | X11 propia, en un hilo |

- **La cabina se decide al compilar** (idea de Eloy): el binario de la cabina no
  lleva nada del simulador. El compilador no lee la variable sola: la marca la
  pasa el guion de compilación de la cabina.
- El teclado se lee «desde fuera» (decisión de Claude) para no depender de la
  ventana del alumno: funciona aunque la ventana activa sea la de su juego.
  Precio conocido: también capta teclas pulsadas en otras aplicaciones, y bajo
  Wayland puro sólo cuando hay una ventana X11 activa (SDL2 y Allegro5 usan X11
  por defecto, así que en la práctica funciona).
- Teclado propuesto (decisión de Claude, cambiable):

  | | palanca | A B C | D E F | START |
  |---|---|---|---|---|
  | P1 | W A S D | J K L | U I O | 1 |
  | P2 | flechas | numérico 1 2 3 | numérico 4 5 6 | 2 |

  Esc = salir.

### La ventana flotante (simulador)

Opcional: `arcade_init(ARCADE_VENTANA)`, y también una variable de entorno
(p. ej. `ARCADE_VENTANA=1`) para abrirla sin recompilar. Pedida por Eloy:

- Dibuja el panel de los dos jugadores: cada botón **iluminado según su
  `light`**, y la **palanca moviéndose**.
- Debajo, un **registro de eventos**: «P1 conectado», «P1 desconectado»,
  «P1: botón A presionado, brillo 255»…
- Corre en su propio hilo, así que se actualiza aunque el loop del alumno sea
  lento.
- No debe robar el foco a la ventana del juego al abrirse.

## Hardware de la cabina (lo que el modo cabina tiene que hablar)

- **Botones**: dos Xinmotek («Xinmotek Dual Controller», mismo id los dos) en
  `/dev/input/eventN`; el número cambia entre arranques, así que se buscan por
  nombre en `/proc/bus/input/devices` (así lo hace el medidor de monedas de
  2026-12-02). El usuario `arcade` está en el grupo `input`. Leer sin
  `EVIOCGRAB`. Qué código es cada botón de cada jugador **hay que medirlo en la
  cabina**: la moneda llega como código 294 por uno de ellos, y por
  `docs/minijuegos.md` y `~/.mame/cfg/default.cfg` se sabe que P1 es la mitad
  del panel de 12 botones y P2 (con moneda y START2) la de 10. Ojo: SDL los
  enumera en orden invertido respecto a MAME (ver CLAUDE.md, «Controles» de
  Hypseus).
- **Luces**: líneas de texto en el FIFO `~/.attract/arduino_fifo` (protocolo en
  `docs/minijuegos.md`: `[` reclama el panel, `P<canal>,<valor>` fija un LED,
  `]` lo suelta). `arduino/moneyBank.py` las reenvía a la Pi (`pi/luces.py`).
  Mapa botón→canal de P1 en `moneyBank.py` (`MAPA_BOTONES`) y de P2
  (`MAPA_BOTONES_P2`); el botón de salir es el canal 0. `minijuegos/main.c` es
  la referencia de cómo se usa hoy (abre el FIFO con `O_NONBLOCK` y se juega
  sin luces si el demonio no está).
- **Escollo conocido**: `moneyBank.py` sólo da por vivo un minijuego si corre
  un proceso llamado `minijuegos` (`minigameAlive()`); con otro nombre soltaría
  el panel. Hay que resolverlo. **`moneyBank.py` es de Eloy: cambios mínimos y
  hablados con él.**
- **Monedero**: el relé sólo se abre si corre `mame` o `hypseus`, así que con
  un juego de alumno la ranura queda cerrada sola. No hay que tocar nada, pero
  hay que comprobarlo.

## En la cabina: la lista «juegos de alumnos»

- Un **display aparte** en Attract-Mode Plus, con su propio emulador y su lista,
  separado de MAME (decisión de Eloy).
- Un directorio con **una carpeta por juego** (ruta a elegir; propuesta:
  `~/shared/roms/alumnos/`).
- **Se compila al agregar, no al jugar, y a mano** (decisión de Eloy): Eloy
  copia la carpeta a la cabina y lanza el guion por ssh. El guion revisa las
  carpetas, compila cada una con `-DARCADE_CABINA` y regenera la lista. El que
  no compila no aparece, y el guion dice cuál y por qué. Los comprimidos que
  traigan las entregas los abre Eloy antes; el guion sólo tiene que rechazar
  una carpeta que traiga un zip/rar en vez del código, diciéndolo.
- **La cabina fuerza la pantalla completa al lanzar el juego** (decisión de
  Eloy, entre tres opciones): el alumno abre la ventana del tamaño que quiera y
  el lanzador de la cabina se encarga de que ocupe la pantalla (1024x768) y
  quede delante del frontend con el foco. Cómo, lo investiga el constructor:
  hay que mirar si la sesión X de GroovyArcade tiene gestor de ventanas
  (`/opt/galauncher/startfe-X.sh`) y qué ofrecen SDL2 y Allegro5 desde fuera.
  Si para algún caso no se puede, queda centrado sobre negro, y se le cuenta a
  Eloy.
- El juego se lanza con el directorio de trabajo en su carpeta, para que valgan
  sus rutas relativas.
- La cabina tiene que tener instalados **Allegro5 y SDL2** con sus complementos
  (image, ttf/font, primitives, audio/acodec, mixer).

### Formato de entrega (estricto, decisión de Eloy)

```
NombreDelJuego/
├── juego.txt        nombre, autores y descripción
├── main.c           el ÚNICO archivo con main()
├── otros.c / .h     opcionales: todos los .c de esta carpeta se compilan juntos
└── recursos/...     imágenes, sonidos, fuentes (estructura libre)
```

0. **`#include "arcade.h"` en `main.c`** (si no, el juego no se puede jugar
   ni cerrar en la cabina).
1. Carpeta **sin comprimir**.
2. **Un solo `main()`, en `main.c`**. Los otros `.c`, en la misma carpeta y sin
   `main`.
3. **Sólo Allegro5 o SDL2** (más `arcade.h`). Se detecta por los `#include` y el
   guion enlaza lo que toque.
4. **Rutas relativas y con las mayúsculas exactas** (la cabina es Linux).
5. Sin compilados ni basura (`.exe`, `.dll`, `.o`, `.git`, proyectos de Visual
   Studio). Si vienen, el guion **los ignora**; es lo único que tolera.

Lo que no cumple queda fuera, y el reporte dice qué regla rompió y en qué
archivo. `juego.txt` lleva el nombre que sale en el menú, los autores y una
descripción (el formato exacto del fichero lo elige el constructor; tiene que
ser fácil de escribir a mano por un alumno). Autores y descripción deberían
verse en el frontend; cómo, lo decide el constructor (AM+ acepta datos extra con
`import_extras` en formato listxml, como se hizo con Dragon's Lair).

### Lo que se vio en las entregas reales (2025 y 2026, 55 proyectos)

Motivó las reglas de arriba. Allegro5 en ~40 de 50 proyectos con código, SDL2
en 7, SDL3 en 1; ninguno usa cabeceras sólo de Windows. Casi todos entregaron
un zip o rar **dentro** de su carpeta (algunos RAR5, que la cabina no abre).
Muchos traen varios `main()` (copias viejas), proyectos de 10-19 `.c`, `.git`,
binarios de Windows y paquetes enteros de Allegro con cientos de `.lib`/`.dll`.
7 proyectos piden archivos con otras mayúsculas que las del disco.

## Lo que queda para el constructor

- Los nombres exactos de las constantes y funciones auxiliares, y del guion de
  compilación de la cabina.
- El formato de `juego.txt` y cómo se muestran autores y descripción en AM+.
- El aspecto de la ventana flotante.
- Cómo se resuelve lo de `minigameAlive()` en `moneyBank.py` (con Eloy).
- Qué pasa si un juego de alumno se cuelga en la cabina (cómo se sale).
- Cómo se prueba: compilar para Windows con MinGW y correrlo con Wine en el
  portátil es posible; **Visual Studio no se puede probar aquí** y hará falta
  que alguien lo compile una vez en un Windows.
