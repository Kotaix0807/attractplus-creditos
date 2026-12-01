# Los scripts Lua del sistema de créditos, explicados a fondo

Este documento explica cómo funciona el código Lua de `creditos/`: qué hace
cada fichero, quién llama a quién, en qué orden, y dónde tocar para cambiar
algo. Está escrito para alguien que sabe programar pero no conoce ni este
código ni la API de Lua que expone MAME.

No repite el *por qué* de las decisiones de diseño — eso está en
`CLAUDE.md` —, sino el *cómo*. Cada módulo lleva además una cabecera
comentada que es la referencia de primera mano.

Para el método de **búsqueda** de la dirección de RAM del contador de
créditos hay un documento aparte: `docs/direcciones-ram.md`.

## Índice

- [Quiero cambiar X: dónde se toca](#quiero-cambiar-x-dónde-se-toca)
- [0. El mapa: quién llama a quién y qué ficheros se leen/escriben](#0-el-mapa)
- [1. `creditos.lua` — el orquestador](#1-creditoslua)
- [2. Los módulos de `creditos.lua`](#2-los-módulos-de-creditoslua)
- [3. `tarifa.lua` — el DIP de tarifa](#3-tarifalua)
- [4. `aviso.lua` — el cuadro de salida](#4-avisolua)
- [5. `memoria.lua` — leer/escribir la RAM del juego](#5-memorialua)
- [6. `cerrojo.lua` — bloquear el botón de moneda](#6-cerrojolua)
- [7. `ajustes.lua` — el parser de `arranque.dat`](#7-ajusteslua)
- [8. `buscar_creditos.lua` — encontrar la dirección](#8-buscar_creditoslua)
- [9. `volcar.lua` — volcar el bloque de `hiscore.dat`](#9-volcarlua)
- [10. `poner_1c1c.lua` — pasada única de tarifa](#10-poner_1c1clua)
- [11. Los scripts de `pruebas/`](#11-los-scripts-de-pruebas)
- [12. Apéndice: chuleta de la API Lua de MAME](#12-apéndice-chuleta-de-la-api-lua-de-mame)

---

## Quiero cambiar X: dónde se toca

| Quiero cambiar… | Fichero | Dónde |
|---|---|---|
| cuánto dura el arranque tapado, la velocidad, `nvram=0`, `limite=`, `barrido=` de un juego | `arranque.dat` | una línea por juego; sin código |
| cómo se tapa y acelera el arranque, cuándo se da por terminado | `arranque.lua` | `ya_arranco()`, `M.fin()`, `M.montar()` |
| una variable `GA_*` nueva, o un ajuste nuevo de `arranque.dat` | `config.lua` | añadir `C.ALGO = ajuste(...)` y documentarla en la cabecera |
| la tarifa (1C/1C, la del panel por juego o global) | `precio.lua` | `M.preparar()`; el análisis de textos de DIP está en `tarifa.lua` |
| el free play de un juego concreto | `freeplay.lua` | las tablas de arriba (`ESCRIBIR_FREEPLAY`, `FREEPLAY_TAP`, `VIDA_FREEPLAY`, `FREEPLAY_NADA`…) |
| lo que se pinta encima del juego (contador, negro, `CARGANDO`, cuadro en modo combinación) | `pantalla.lua` | `M.pintor()` |
| el texto o la lógica del aviso al salir | `aviso.lua` | `a.lineas()`, `a.frame()`, `a.puede_quedar()` |
| cuándo se cierra el botón de moneda | `cerrojo.lua` (`c.motivo()`) y `lleno` en `creditos.lua` (montaje del cerrojo, `maquina_llena()`) | |
| las órdenes del panel web (`salir`, `insertar N`, `pulsar`) | `panel.lua` | `M.paso()`; el lado del panel es `panel/acciones.py` |
| qué se escribe en `~/.attract` (relé, display, LEDs, `monedas.log`) | `ficheros.lua` | una función por fichero; las rutas en `config.lua` |
| cómo se lee un botón, el antirrebote | `entradas.lua` | `M.pulsador()`, `M.lector()` |
| leer el contador de un juego raro (BCD, dos bytes, copias, complemento) | `memoria.lua` | `M.acceso()`; la marca va en `creditos.dat` |
| la dirección del contador de un juego | `creditos.dat` | una línea; se busca con `buscar_creditos.sh` |
| la grabación de vídeo (`videos.sh`, `grabar.sh`) | `grabar.lua` | |
| el orden de lo que pasa cada frame | `creditos.lua` | `por_frame()` |

---

## 0. El mapa

MAME sólo conoce **`creditos.lua`**: es el `-autoboot_script`. Todos los
demás son módulos que él carga con `dofile()` desde su propio directorio
(sacado de `debug.getinfo(1,'S').source`).

```
                MAME:  -autoboot_script creditos.lua  -autoboot_delay 0
                                     │
                                     ▼
                              creditos.lua   (orquestador: monta y llama en orden)
                                     │ dofile
   ┌──────────┬──────────┬──────────┼──────────┬──────────┬──────────┐
   ▼          ▼          ▼          ▼          ▼          ▼          ▼
config.lua entradas  ficheros   precio.lua  arranque   panel.lua  pantalla
  │ usa      .lua      .lua       │ usa      .lua                 .lua
  ▼                               ▼          grabar.lua freeplay.lua
ajustes.lua                    tarifa.lua
(arranque.dat)                 (DIP)
                         sin API de MAME, probados con lua a secas:
                memoria.lua (contador de la RAM)  cerrojo.lua  aviso.lua
```

Dos clases de módulo:

- **Puros** (`memoria.lua` salvo `M.espacio`, `cerrojo.lua`, `aviso.lua`,
  `ajustes.lua`, el pulsador de `entradas.lua`): no tocan `manager.machine`.
  Reciben funciones (`leer`, `bloquear`, `soltar`, `log`…) y por eso se
  prueban con `lua` a secas en `pruebas/prueba_*.lua`.
- **Con MAME** (`config`, `precio`, `freeplay`, `arranque`, `panel`,
  `grabar`, `pantalla`, `tarifa`): reciben el contexto `K` (sección 1.3) y
  hablan con la máquina.

Ficheros de datos:

| Fichero | Quién escribe | Quién lee |
|---|---|---|
| `creditos/creditos.dat` | a mano / `buscar_creditos.sh` / `importar_cheats.py` | `memoria.lua` |
| `creditos/arranque.dat` | a mano / plugin Arranque / `escribir_ajuste.py` | `config.lua` vía `ajustes.lua` |
| `~/.attract/tarifa_juego/<set>`, `tarifa_global` | el panel web | `precio.lua`, `config.lua` |
| `~/.attract/monedero_switch`, `aviso_led`, `botones_juego` | `ficheros.lua` (y `panel.lua` para `botones_juego`) | `arduino/moneyBank.py` |
| `~/.attract/creditos_juego`, `juego_actual`, `monedas.log` | `ficheros.lua` | el panel web |
| `~/.attract/panel_cmd` | el panel web | `panel.lua` (lo renombra antes de leer) |

Cada fichero de `~/.attract` se apaga con su variable `=off`
(`GA_MONEDERO_SWITCH`, `GA_CREDITOS_JUEGO`, `GA_AVISO_LED`, `GA_PANEL_CMD`,
`GA_MONEDAS_LOG`, `GA_JUEGO_ACTUAL`, `GA_BOTONES_JUEGO`, `GA_TARIFA_GLOBAL`).
Las pruebas y `videos.sh` los apagan todos, para no mover el relé de verdad
ni ensuciar `monedas.log`.

`buscar_creditos.lua`, `volcar.lua`, `poner_1c1c.lua` y `fijar_tarifa.lua`
son otros `-autoboot_script`, pero de herramienta: se lanzan a mano (o desde
su `.sh`), hacen una cosa y salen.

**El monedero compartido con el frontend ya no está** (quitado el
2026-11-30): `GA_MONEDERO`, `GA_CREDITOS`, `GA_ARCHIVO`, `GA_COBRO`,
`GA_SINCRONIZAR`, `creditos.txt`, `monedero.lua` y el sincronizador de
`memoria.lua`. Vive entero en las ramas `monedero-frontend` y
`creditos-monedero-frontend`. El plugin `config/plugins/Creditos.nut` sigue en
el repo, desactivado y huérfano (nadie lee ya `creditos.txt`): candidato a
podar.

---

## 1. `creditos.lua`

### 1.1 Papel

Lo lanza el emulador de AM+ (`config/cabina/groovymame.cfg`) con
`-autoboot_delay 0`: con retardo, lo pulsado en esos segundos entraba gratis
(ver `CLAUDE.md`, «El arranque tapado»). Corre con monedas de verdad y hace
cinco cosas, cada una en su módulo: tapa el arranque (`arranque.lua`), deja
la tarifa que toca y quita los créditos que trae la NVRAM (`precio.lua`,
`freeplay.lua`), cuenta monedas y créditos y se lo dice al demonio del
Arduino y al panel (`ficheros.lua`), frena la salida si quedan créditos dentro
(`aviso.lua`, `pantalla.lua`) y atiende al panel web (`panel.lua`).

Él mismo sólo conserva lo que cruza varios módulos: el estado global, el
montaje, los pasos de `por_frame` que tocan la moneda y la cuenta, y la
inserción de monedas (`insertar()`, que usan el panel y el free play).

### 1.2 El montaje, en orden

1. **Reinicio de placa.** Si ya existe `GA_ESTADO.deshaceres` es que la placa
   se reinició y MAME relanzó el script (Elevator Action). Se ejecutan los
   deshaceres de la ejecución anterior **antes** de tomar nota de nada.
2. **Módulos.** `ajustes`, `tarifa`, `memoria`, `cerrojo` y `aviso` son
   opcionales (sin ellos se pierde esa función). `config`, `entradas`,
   `ficheros`, `precio`, `freeplay`, `arranque`, `panel`, `grabar` y
   `pantalla` son imprescindibles: si falta uno, el script no hace nada y
   MAME corre como si no estuviera.
3. `C = config(MI_DIR, log, AJU)`, `F = ficheros(C)`.
4. **La moneda.** `E.campo(C.TOKEN)` busca `COIN1`. Si no hay (consolas,
   ordenadores) se sale sin error.
5. **La tarifa.** `PRE.preparar(C, T, FP, log)`. Si cambió algún DIP, se hace
   `hard_reset` (la placa sólo lee la tarifa en frío; un `soft_reset` no
   basta en mwalk). `GA_RESET_TARIFA` evita hacerlo dos veces. El reinicio
   lo hace `creditos.lua` y no `precio.lua` porque necesita sus globales.
6. **`GA_ESTADO`** se crea con todos sus campos comentados por grupo
   (arranque, contador de la RAM, monedas del jugador, aviso, panel y free
   play).
7. **El contexto `K`** y `iniciar(K)` de `freeplay`, `panel`, `arranque`,
   `grabar` y `pantalla`.
8. `FP.start_moneda()` (antes de copiar la secuencia de la moneda).
9. **Detector de moneda y cerrojo.** Se copia la secuencia del botón con
   `emu.input_seq(...)` y el pulsador lee el botón **físico** con
   `input:seq_pressed(seq)`: así no ve nuestros `set_value`. El cerrojo se
   monta sobre la secuencia **por defecto** (`set_default_input_seq`, que no
   ensucia el `.cfg`), con `lleno` = máquina llena, y `bloquear` comprueba
   que surtió efecto.
10. **Lectores** de salir, START1/2, las flechas del aviso y el bloqueo de
    START (`entradas.lua`).
11. **El contador de la RAM**, si `creditos.dat` conoce el juego:
    `MEM.espacio` + `MEM.acceso` dan `leer_ram`/`escribir_ram`; el barrido
    (`e.limpiar`) sólo en direcciones comprobadas y nunca en free play;
    `MEM.contador{...}`. Una dirección importada (`# (cheat)`) queda en
    `e.a_prueba` hasta que una moneda del jugador demuestre que es el
    contador.
12. `FP.montar()`, `ARR.montar()` (NVRAM, pantalla negra, turbo).
13. **El aviso** (`AV.nuevo`), con `dentro` = la lectura exacta, que devuelve
    `nil` mientras haya `a_prueba`.
14. **El pintor**: `emu.register_frame_done` acumula callbacks y no se
    pueden quitar, así que se registra uno solo (`GA_PINTOR_PUESTO`) que
    llama a `GA_ESTADO.pintor`, que es `PANT.pintor`.
15. `F.juego_actual()`, `PAN.escribir_botones()`.
16. **Atajo**: si no hay inserción, aviso, contador, grabación ni buzón del
    panel, no se suscribe nada.
17. `emu.add_machine_frame_notifier(por_frame)` y su `unsubscribe` en los
    deshaceres (si no, tras un reinicio de placa `por_frame` correría dos
    veces por frame).

### 1.3 El contexto `K` y la trampa de las globales

Los módulos con MAME reciben en `iniciar(K)` una tabla con lo que comparten:

```lua
K = { estado = function() return GA_ESTADO end,
      C, log, F, E, G = grabar,
      campo, empezar_insercion, freeplay, freeplay_dip, rotulo_gratis }
```

**Los módulos cargados con `dofile` NO ven las globales del script de
autoboot.** MAME le da a ese script su propio entorno, y `dofile` carga en
otro: dentro de un módulo, `GA_ESTADO` vale `nil` sin dar error. Por eso el
estado les llega por `K.estado()`, que devuelve el `GA_ESTADO` vigente (tras
un reinicio de placa es otro). `pruebas/globales.sh` lo vigila: las `GA_*`
sólo se permiten en los scripts de autoboot.

### 1.4 `GA_ESTADO` y las otras globales

`GA_ESTADO` es global a propósito: si fuera local del chunk, el recolector
de basura podría llevarse la suscripción al notificador y `por_frame` dejaría
de dispararse sin avisar. Por la misma razón las globales **sobreviven** al
reinicio de placa, de ahí `deshaceres`: funciones que deshacen lo tocado
(velocidad, silencio, secuencia de la moneda, bloqueo de START,
suscripción). Capturan copias locales, no `GA_ESTADO`, porque cuando se
ejecutan la global ya es la de la ejecución siguiente.

Las otras dos: `GA_PINTOR_PUESTO` (el pintor se registra una vez por
proceso) y `GA_RESET_TARIFA` (el `hard_reset` de la tarifa, una vez).

### 1.5 `por_frame()`, paso a paso

El orden importa; está en `creditos.lua`, al final de «El bucle de cada
frame».

| # | Paso | Dónde | Qué hace |
|---|---|---|---|
| 1 | `GRA.paso()` | `grabar.lua` | modos de grabación (sólo con `GA_GRABAR*`) |
| 2 | `PAN.paso(e)` | `panel.lua` | lee `panel_cmd`; con `salir` cierra MAME y corta el frame |
| 3 | `FP.paso_vida(e)` | `freeplay.lua` | free play por vida |
| 4 | `ARR.paso(e)` | `arranque.lua` | arranque tapado: barrido adelantado, detección de «listo», `M.fin()` restaura y abre el cerrojo |
| 5 | `paso.comprobar_moneda` | `creditos.lua` | ¿la moneda llegó al contador? Si no y el contador no se movió, aprende el tope |
| 6 | `insertar(e)` | `creditos.lua` | inserción en curso (panel, free play): pulso/hueco con `set_value` |
| 7 | `paso.moneda_del_jugador` | `creditos.lua` | flanco del botón físico; cerrojo; `aviso.entra`; `monedas.log`; arma la prueba de `a_prueba` y la comprobación |
| 8 | `e.cerrojo.frame()` | `cerrojo.lua` | **después** de contar: la última moneda que cabe entra |
| 9 | `paso.tope_otra_ranura` | `creditos.lua` | START-moneda de la otra ranura (ssriders P2) |
| 10 | `paso.gracia_barrido` | `creditos.lua` | sigue barriendo créditos de NVRAM que aparecen tarde (defender), **después** del gancho de la moneda |
| 11 | `paso.creditos_por_moneda` | `creditos.lua` | mide cuántos créditos da una moneda (para «máquina llena») |
| 12 | `paso.switch_monedero` | `creditos.lua` → `ficheros.lua` | relé: `0` arrancando, en free play o llena; `1` si no |
| 13 | `paso.creditos_dentro` | `creditos.lua` → `ficheros.lua` | créditos dentro de la máquina (`creditos_juego`, lo lee el panel) |
| 14 | `paso.cuenta(e, s1, s2)` | `creditos.lua` | resuelve `a_prueba`; con contador, `memoria.frame()` + free play por RAM; sin él, estima por START |
| 15 | `paso.aviso(e, s1, s2)` | `creditos.lua` + `aviso.lua` | máquina de estados del aviso, LEDs, frenar la salida, bloqueo de START |

**Frenar la salida sin tocar mapeos** (paso 15): `uiinput:reset()` deja los
eventos de UI en `SEQ_PRESSED_RESET`, y `check_ui_inputs()`, que corre
después que nosotros (`ui.cpp:970`), no los vuelve a poner a true mientras la
tecla siga pulsada (`uiinput.cpp:95`). Nada persiste: es mucho mejor que
`set_typeseq`, que se guarda en el `.cfg`.

**`insertar()` no la ve el detector**: `set_value` es un OR con la
secuencia física y el detector lee el botón físico, así que los créditos del
panel y del free play no cuentan como monedas del jugador.

### 1.6 Variables de entorno

La lista completa, con sus valores por defecto, está en la cabecera de
`config.lua` (y resumida en `CLAUDE.md`). Regla: **entorno > línea del juego
en `arranque.dat` > línea `defecto` > valor de `config.lua`**. El entorno va
en frames y el fichero en segundos.

---

## 2. Los módulos de `creditos.lua`

Cada uno tiene en su cabecera el «Uso» exacto. Aquí, lo que hace y lo que
no es obvio.

### 2.1 `config.lua`

Devuelve `function(MI_DIR, log, AJU) -> C`. Lee todas las `GA_*` y
`arranque.dat` (vía `ajustes.lua`) y deja una tabla `C` con todo ya
resuelto y en frames: `C.ROM`, `C.TOKEN`, `C.ARRANQUE`, `C.LIMITE`,
`C.TARIFA`, `C.FREEPLAY_N`… y las rutas de `~/.attract` (`nil` si la
variable vale `off`). Avisa por el log de las líneas raras de `arranque.dat`.
Es el único sitio donde se añade un ajuste nuevo.

### 2.2 `entradas.lua`

- `M.pulsador(leer, hueco)` — flancos con antirrebote (`hueco` frames
  ignorados tras cada pulsación; `GA_ANTIRREBOTE`, 8). No habla con MAME:
  recibe la función que lee el botón, así las pruebas la sustituyen
  (`GA_ESTADO.pulso_moneda.leer`). Antes vivía en `monedero.lua`.
- `M.campo(token)` → campo, etiqueta del puerto. Compara por `type`, nunca por
  nombre (los nombres van traducidos).
- `M.lector(token, log)` → función que lee la tecla física con
  `ioport:type_pressed`.
- `M.bloqueo_start()` — cerrar START tras el aviso, para que el START que
  cierra el cuadro no le dé también al juego.

### 2.3 `ficheros.lua`

`function(C) -> F`. Una función por fichero de `~/.attract`: `F.switch`,
`F.creditos_juego`, `F.aviso_led`, `F.registrar_moneda(evento, n)`,
`F.leer_panel_cmd`, `F.juego_actual`. Todo atómico (temporal + `rename`) y
nada revienta, porque se llama desde el callback de frame. `monedas.log`
lleva una línea por **moneda** (los ingresos son monedas × valor).

### 2.4 `precio.lua`

`M.preparar(C, T, FP, log)` decide la tarifa de este arranque: primero
`tarifa_juego/<set>`, luego `tarifa_global`, luego `GA_TARIFA` (1C/1C por
defecto). Escribe los DIP que hagan falta (coinage, free play por DIP vía
`FP.coinage`) y devuelve `{ monedas_por, creditos_por, gratis, freeplay,
freeplay_dip, dip_cambiado }`. Con `dip_cambiado`, `creditos.lua` reinicia la
máquina. Un Coinage pegado en Free Play de una sesión anterior se devuelve a
1C/1C.

### 2.5 `freeplay.lua`

Todas las tablas por juego del free play y las cinco vías, por este orden:
DIP de la placa (manda el DIP y aquí no se toca nada), escritura del contador
(`ESCRIBIR_FREEPLAY`), tap de lectura (`FREEPLAY_TAP`), vida
(`VIDA_FREEPLAY`) y, por defecto, meter una moneda por la ranura cuando
quedan pocos créditos. `FREEPLAY_NADA`: juegos sin START propio, donde START
mete la moneda. Cada entrada se midió en la cabina y lo dice su comentario.
Funciones: `iniciar`, `coinage`, `start_moneda`, `preparar_ram`, `montar`,
`paso_vida`, `paso_escritura`, `paso_ram`.

### 2.6 `arranque.lua`

El arranque tapado. `M.montar()` aplica `nvram=0`, pone el cerrojo en
`listo=false`, tapa la pantalla y quita el freno (velocidad, silencio,
frameskip, guardando lo que había en `e.turbo` y en los deshaceres).
`M.paso(e)` lleva la cuenta de frames, adelanta el barrido con `barrido=N` y
mira si la placa está lista (`ya_arranco`: segundos fijos, o con `auto=1` el
contador a cero y quieto, o quieto 3× en placas con NVRAM). `M.fin()`
restaura el emulador, cierra el asentamiento del contador (`asentar_ya`, que
dispara el barrido), arma la gracia y abre el cerrojo. Con `segundos=0` no hay
ventana y la velocidad no se aplica (lo avisa el log).

### 2.7 `panel.lua`

Las órdenes de `panel_cmd`: `salir` (`machine:exit()`), `insertar N`
(créditos gratis vía `empezar_insercion`; no se cobran) y `pulsar <control>`
(el joystick virtual, `PULSO` frames). Al arrancar escribe `botones_juego`
para los LEDs. Con Hypseus estas órdenes no llegan aquí: las manda
`panel/acciones.py` por XTEST.

### 2.8 `grabar.lua`

Los dos modos de vídeo, inertes en la cabina normal: `GA_GRABAR`
(`videos.sh`, el clip de muestra, acelerando la carga y grabando sólo la
ventana del clip) y `GA_GRABAR_TECLA` (`grabar.sh`, el jugador graba con una
tecla, por flanco de `input:code_pressed`). `G.activo()` dice si hay que
suscribir `por_frame` aunque no haya nada más que vigilar.

### 2.9 `pantalla.lua`

`M.pintor()`, una vez por frame desde `frame_done`, en
`render.ui_container` (el de la pantalla rota con el juego). Pinta la
pantalla negra y `>> CARGANDO` durante el arranque, `CREDITOS N` / `JUEGO
GRATIS` sólo con un número de verdad (dirección comprobada y no a prueba), el
rótulo de grabación y el cuadro de aviso (con las flechas de colores en el
modo combinación). Los recuadros se miden con `manager.ui:get_string_width`.
`screen:snapshot()` no captura esta capa: para verlo hay que capturar la
ventana.

---

## 3. `tarifa.lua`

### 3.1 Propósito

Analiza el DIP switch de tarifa ("Coinage") de la máquina en marcha:
encuentra cuál es, interpreta su texto actual, y sabe calcular qué valor
hay que poner para conseguir 1 moneda = 1 crédito. Es la única pieza de
**hechos** sobre la tarifa; qué hacer con esos hechos (forzar 1C/1C,
compensar, o no tocar nada) es una decisión que toman `precio.lua` y
`poner_1c1c.lua`, cada uno a su manera, cargando este mismo módulo con
`dofile` para no duplicar el análisis.

### 3.2 Cómo se invoca

Biblioteca cargada con `dofile`, tanto desde `precio.lua` (vía `creditos.lua`) como desde
`poner_1c1c.lua`. A diferencia de `aviso.lua`/`memoria.lua`/`cerrojo.lua`,
**sí** llama directamente a `manager.machine.ioport`, porque su trabajo es
inherentemente inspeccionar el estado real de los DIP de la máquina en
marcha — no hay forma razonable de fingir eso sin montar una maqueta
completa de MAME, así que sus pruebas (`prueba_tarifa.lua`) sólo cubren las
dos funciones puras (`M.partir`, `M.con_premio`), no `M.buscar_dip` ni
`M.valor_1c1c` con un DIP real.

No tiene variables de entorno propias.

### 3.3 Funciones

- **`M.partir(texto)`** — interpreta el texto de un ajuste de DIP y
  devuelve `monedas, creditos, es_gratis` (o `nil` si el texto no se
  reconoce como una tarifa). Cubre tres formatos, en este orden:
  1. `"Free Play"` (sin distinguir mayúsculas) → `0, 0, true`.
  2. La forma larga más común, `"N Coin(s)/M Credit(s)"`
     (patrón `'(%d+)%s*coins?%s*/%s*(%d+)%s*credits?'`), tomando siempre
     el **primer tramo** de un texto compuesto como
     `"1 Coin/1 Credit, 5 Coins/6 Credits"` — el que aplica a la primera
     moneda.
  3. La forma compacta de Konami/Sega, `"A 1/1 B 1/1 C 1/1"`
     (patrón anclado `'^a%s+(%d+)%s*/%s*(%d+)'`) — sólo mira la ranura A,
     que es la que corresponde a `COIN1`.
  4. Un `"1/1"` pelado, por si acaso, como último recurso.

  Si nada casa, devuelve `nil` — y eso es exactamente lo que hace que
  `poner_1c1c.lua` y `tarifa_vigente()` sepan distinguir un ajuste de
  tarifa real de textos como `"Off"`, `"Upright"` o `"256 (Cheat)"`.

- **`M.buscar_dip()`** — recorre **todos** los puertos y **todos** los
  campos de la máquina buscando DIP switches (`campo.type_class ==
  'dipswitch'`) cuyos `campo.settings` (tabla valor→texto) contengan al
  menos un ajuste que `M.partir` reconozca como tarifa. Cada candidato
  encontrado se cuenta (`aciertos`). Como `pairs()` **no garantiza orden**,
  y hay placas con "Coin A" y "Coin B" (dos DIP de tarifa distintos), los
  candidatos se ordenan con `table.sort` — primero por número de aciertos
  descendente, luego por clave (`etiqueta/nombre`) alfabética — para que la
  elección sea **determinista** entre ejecuciones. Devuelve el primero (o
  `nil` si no hay ninguno), como una tabla con `clave`, `etiqueta`,
  `nombre`, `campo` y `aciertos`.

- **`M.ajuste_actual(dip)`** — simplemente
  `dip.campo.settings[dip.campo.user_value]`: el texto del ajuste que la
  máquina tiene puesto ahora mismo.

- **`M.con_premio(texto)`** — un texto "tiene premio" si contiene una coma.
  Los textos con premio son del estilo `"1 Coin/1 Credit, 2/3"`: la primera
  moneda da un crédito, pero acumular dos da tres. Sirve para avisar al
  usuario de que la tarifa tiene premio en ese juego
  (`precio.lua`) y para preferir la variante sin premio al fijar 1C/1C.

- **`M.valor_1c1c(dip)`** — recorre `dip.campo.settings` buscando ajustes
  que `M.partir` interprete como `1 moneda = 1 crédito` sin ser gratis.
  Entre los candidatos, prefiere **el que no tenga premio**
  (`not M.con_premio(texto)`) y, a igualdad, **el valor numérico más bajo**.
  De nuevo, esto es determinismo frente a `pairs()`: sin ordenar el
  criterio de desempate, un juego con varios ajustes `"1 Coin/1 Credit"`
  distintos (como `mwalk`, que tiene cuatro) podría elegir uno diferente en
  cada pasada. Devuelve `valor, texto, sin_premio`.

### 3.4 Flujo de datos

`precio.lua` llama a `T.buscar_dip()`, `T.ajuste_actual(dip)`,
`T.partir(texto)`, `T.con_premio(texto)` y, si toca fijar la tarifa,
`T.valor_1c1c(dip)` seguido de una escritura directa a
`dip.campo.user_value`. `poner_1c1c.lua` hace exactamente la misma
secuencia, pero como programa independiente que se ejecuta una vez por
juego y termina.

### 3.5 Trampas y decisiones no obvias

- **Los textos vienen traducidos por MAME** a la interfaz configurada; el
  analizador espera inglés. De ahí que `config.lua` ofrezca
  `GA_TARIFA=off` como escape total quitando de en medio cualquier
  interpretación de DIP.
- **Nunca se compara con `==` un texto entero**: siempre se usan patrones,
  precisamente porque el mismo concepto se expresa de formas distintas
  según el fabricante (Namco/Taito vs. Konami/Sega).
- **El orden de `pairs()` no está garantizado en Lua**, y este módulo lo
  tiene en cuenta dos veces (en `buscar_dip` y en `valor_1c1c`) con un
  criterio de desempate explícito — un detalle fácil de pasar por alto que,
  sin él, produciría resultados que "a veces cambian solos" entre una
  ejecución y la siguiente exactamente con los mismos datos.

### 3.6 API de MAME usada

- `manager.machine.ioport.ports` — todos los puertos.
- `port.fields` — campos del puerto, indexados por nombre traducido.
- `campo.type_class` — para filtrar sólo los DIP switches
  (`'dipswitch'`).
- `campo.settings` — tabla `valor -> texto` de los ajustes posibles.
- `campo.user_value` — se lee (para saber el ajuste actual) y se escribe
  (para fijarlo); MAME lo persiste en el `.cfg` del juego.

---

## 4. `aviso.lua`

### 4.1 Propósito

El **cuadro de aviso** cuando el jugador va a salir dejando créditos dentro.
Con monedas de verdad esos créditos son dinero perdido. Decide si hay algo
que avisar, cuenta cuántos créditos hay (exactos con la dirección de RAM,
estimados si no), lleva la máquina de estados «frenar / esperar
confirmación / dejar salir» y prepara el texto. No dibuja: eso es
`pantalla.lua`. No habla con MAME, así que se prueba con
`pruebas/prueba_aviso.lua`.

### 4.2 `M.nuevo(op)`

`op.dentro` (función de lectura exacta, opcional), `op.espera` (frames que
aguanta el cuadro sin respuesta, `GA_AVISO_ESPERA`, 300), `op.guarda`
(antirrebote de la tecla de salir, `GA_AVISO_GUARDA`, 15) y `op.log`. Lleva
`entrado`, `metido` (lo que metió el jugador), `consumido`, `estado`
(`'jugando'`/`'avisando'`) y el progreso de la combinación de confirmación.

### 4.3 Funciones

- **`a.entra(n)`** — el jugador mete `n` créditos. Suma a `entrado` y `metido`.
- **`a.dentro()`** — la lectura exacta si la hay; si no,
  `entrado - consumido`, nunca negativo.
- **`a.seguro()`** — `true` si el número viene de la RAM.
- **`a.puede_quedar()`** — con lectura exacta, `dentro() > 0`; sin ella,
  `metido > 0`. Decisión de Eloy: estimando, mejor molestar de más que
  callarse con créditos pagados dentro.
- **`a.consume(n)`** — resta, con tope en `entrado - consumido`. Sin el tope,
  cada START que el juego ignora con la partida en marcha generaba una deuda
  que dejaba el aviso mudo.
- **`a.frame(salir, seguir, dirs)`** — una vez por frame. Devuelve `nil`,
  `'bloquear'` (comerse la tecla de UI y pintar el cuadro) o `'salir'`. Se
  confirma con la combinación arriba-abajo-izquierda-derecha + salir
  (`GA_AVISO_COMBO`, por defecto) o con salir dos veces si `dirs` es `nil`.
  START cancela. Un flanco de salir dentro de `guarda` es rebote, no
  confirmación. El cuadro se rinde por inactividad **sin salir**: ante la
  duda, la partida sigue.
- **`a.visible()`**, **`a.led_estado()`** — para el pintor y los LEDs.
- **`a.lineas()`** — el texto del modo salir×2. «DEJAS N CREDITOS» sólo con
  `a.seguro()`; estimando, «PUEDE(N) QUEDAR…», y sin número si la estimación
  es 0. Siempre termina con «SI SALES AHORA LOS PIERDES».

### 4.4 Flujo y trampas

`creditos.lua` lo crea en el montaje con `dentro` = `memoria.dentro()`, que
devuelve `nil` mientras haya `a_prueba`: anunciar el byte de una dirección
sin comprobar sería peor que estimar. Cada frame: `a.entra` en cada moneda
aceptada, `a.consume` con lo que se pierde o con los START estimados, y
`a.frame(...)` en `paso.aviso`.

- **La guarda** arregló el «a veces no avisa»: una pulsación con rebote daba
  dos flancos, el primero pintaba el cuadro y el segundo lo confirmaba.
- **Nunca se afirma un número sin lectura exacta.**

---

## 5. `memoria.lua`

### 5.1 Propósito

Leer y escribir el contador de créditos de la RAM cuando `creditos.dat`
conoce la dirección, y llevar la cuenta de lo que entra y lo que el juego se
lleva. Salvo `M.espacio`, no habla con MAME: se prueba con
`pruebas/prueba_memoria.lua`.

### 5.2 Funciones

- **`M.entrada(ruta, juego)`** — busca el juego en `creditos.dat`
  (`pacman @:maincpu,program,4e6e`). Devuelve `cpu`, `espacio`, `dir` (la que
  se lee), `dirs` (todas las copias, donde se escribe: `b60+bbd+1100` en
  Q\*bert), `comprobada` (`false` con `(cheat)`), `bcd` (palabra suelta al
  final) y las marcas de placas raras (`decenas`, `nibble_alto`,
  `complemento`). `nil` si no está.
- **`M.espacio(entrada)`** — dónde vive el contador: el espacio de la CPU, o
  un *share* si se escribe `<nombre>/share` (Missile Command: leer por la CPU
  dispara `trampoline_r` y puede corromper su vídeo). Necesita MAME.
- **`M.acceso(entrada, esp)` → `leer, escribir`** — en **créditos**, no en
  bytes. Es el único sitio por el que pasan marcador, aviso, barrido y tope,
  así que aquí se traduce: BCD (un nibble > 9 se devuelve tal cual, la RAM aún
  no está asentada), dos bytes de dígito (`decenas`, Namco; `nibble_alto`,
  berzerk), varias copias (se lee la primera, se escriben todas) y el
  complemento a 1 de las CMOS de Midway (mk). `esp` es cualquier cosa con
  `read_u8`/`write_u8`, así que se prueba sin MAME.
- **`M.contador(op)`** — sigue el byte frame a frame. `op.leer`,
  `op.asentar` (frames antes de contar), `op.al_asentar` (el barrido),
  `op.max_salto` (4).
  - `c.frame()`: mientras se asienta sólo toma nota; al asentarse llama a
    `al_asentar` y **relee**, para que la limpieza no cuente como consumo.
    Luego, subidas de 1..4 a `entrado`, bajadas a `consumido`, y los saltos
    mayores a `raros` (un reset de placa no es una partida).
  - `c.asentar_ya()`: lo llama `arranque.lua` al terminar el arranque, que
    sabe mejor cuándo la RAM es de fiar.
  - `c.dentro()`: `nil` mientras no esté asentado (mejor nada que un 176
    inventado).

---

## 6. `cerrojo.lua`

### 6.1 Propósito

Cierra el botón de moneda cuando la moneda se perdería. Dos razones, y las
dos son monedas que la placa tiraría:

- **arrancando** (`c.listo = false`): durante su test la placa ignora las
  monedas (Q\*bert llegó a 52 créditos sin pagar). Lo pone y lo quita
  `arranque.lua`.
- **llena** (`op.lleno()`): ya tiene los créditos que admite (`limite=` de
  `arranque.dat` o el tope aprendido; 1943 se clava en 9). La función la da
  `creditos.lua` (`maquina_llena`, y en START-moneda «contador ≥ 1»).

No habla con MAME: recibe `bloquear`/`soltar`, que en `creditos.lua` son
`set_default_input_seq` con la secuencia vacía o la original. Se prueba con
`pruebas/prueba_cerrojo.lua`. `GA_CERROJO=0` lo apaga.

### 6.2 Funciones

- **`c.motivo()`** — `'arrancando'`, `'lleno'` o `nil`.
- **`c.moneda()`** — en cada pulsación detectada; `false` (y cuenta en
  `rechazadas`) si está echado o arrancando.
- **`c.frame()`** — una vez por frame, **después** de contar la moneda, para
  que la última que cabe entre. Sólo llama a `bloquear`/`soltar` cuando el
  estado cambia. `echado` empieza en `nil`, así el primer frame siempre
  decide.

### 6.3 Trampas

- **`set_input_seq` no**: escribe `NONE` en el `.cfg`, que se guarda antes de
  los notificadores de salida; salir con el cerrojo echado dejaría el botón
  muerto. `set_default_input_seq` no deja rastro.
- **El detector lee la secuencia original copiada**, así que ve la pulsación
  con el cerrojo echado y la puede rechazar y anotar.
- **Si el juego trae secuencia propia en su `.cfg`, `defseq` no manda**: la
  función `bloquear` de `creditos.lua` relee la secuencia y avisa una vez por
  el log. Se arregla quitando el mapeo por juego.
- Ya no hay límite por saldo de monedero: eso era del monedero compartido.

---

## 7. `ajustes.lua`

### 7.1 Propósito

Parsea `arranque.dat` (nombre de set + pares `clave=valor`) y ofrece un
"consultor" con la precedencia ya resuelta: variable de entorno > línea del
juego > línea `defecto` > valor interno de `config.lua`. Es la pieza que
permite que **casi todos** los parámetros de arranque de `creditos.lua`
(velocidad, segundos de arranque tapado, nvram, barrido, contador,
límite...) se configuren por juego sin tocar código ni variables de
entorno.

### 7.2 Cómo se invoca

Biblioteca cargada con `dofile` desde `creditos.lua` y usada por
`config.lua`. No es un
`-autoboot_script`; no llama a la API de MAME en absoluto — sólo usa
`io.open` y patrones de texto, así que se prueba entera sin MAME
(`pruebas/prueba_ajustes.lua`). Los "GA_*" con equivalente en `arranque.dat`
(cabecera de `config.lua`) no los lee este fichero: los
lee `config.lua` a través de las funciones `a.valor`/`a.frames` que este
módulo expone, pasándole `os.getenv` como argumento.

### 7.3 Formato del fichero (`arranque.dat`)

```
defecto  velocidad=0 segundos=5 max=30
pacman   segundos=7
simpsons velocidad=2 segundos=15 fijo=1
```

- Una línea por juego (o la especial `defecto`, que vale para los que no
  tengan línea propia).
- Comentarios con `#` hasta fin de línea; se recortan antes de analizar
  nada más.
- Los valores se guardan en **segundos** dentro del fichero; los que
  representan tiempo se convierten a frames al consultarlos con
  `a.frames(...)` (a 60 Hz por defecto). Los que no son tiempos (banderas,
  porcentajes) se consultan con `a.valor(...)` y se quedan tal cual.

### 7.4 Funciones

- **`M.leer(ruta)`** — abre el fichero; si no existe, devuelve una tabla
  vacía (`{ defecto={}, juegos={}, avisos={} }`) y un segundo valor con el
  mensaje de error, sin reventar. Por cada línea no vacía (tras quitar
  comentario y espacios de los bordes):
  - Extrae el primer token como `nombre` y el resto como pares
    `clave=valor` con `linea:gmatch('(%w+)%s*=%s*([%w%.%-]+)')`; cada valor
    se intenta convertir a número, y si no es numérico se guarda como
    cadena (por ejemplo, para un ajuste de texto que no exista todavía,
    aunque hoy todos los ajustes que usa `creditos.lua` son numéricos).
  - Si `nombre` contiene un `=` (señal de una línea corrupta donde el
    separador entre el nombre y el primer `clave=valor` no era un
    espacio — pasó de verdad, con un `?` literal), se apunta en
    `r.avisos` **en vez de** guardarse como un juego nuevo: sin este aviso,
    esa línea se interpretaría como un "juego" cuyo nombre es el texto
    entero, y sus ajustes reales no se aplicarían nunca, en silencio.
  - Si el nombre es `'defecto'`, sus ajustes van a `r.defecto`. Si no, van a
    `r.juegos[nombre:lower()]` — **en minúsculas**, para que el nombre del
    set en `arranque.dat` no dependa de cómo se haya escrito.

  Importante para quien mantiene el fichero de la cabina: **este parser en
  Lua 5.5 no puede reasignar la variable de control del `for` (`cruda`)**
  porque en esa versión es `const`; el código ya la respeta usando una
  variable nueva (`linea`) para la versión recortada, precisamente por eso
  (comentario explícito en el código, y detalle repetido en `CLAUDE.md`
  sobre el mismo error en el plugin `data` de MAME).

- **`M.para(tabla, juego, entorno)`** — construye el consultor para un
  juego concreto. `entorno` es una función `nombre -> valor|nil` (se le
  pasa `os.getenv`, o una función de mentira en las pruebas). Devuelve una
  tabla `a` con:
  - `a.propios` — los ajustes de la línea de este juego (o `{}` si no
    tiene).
  - `a.defecto` — los de la línea `defecto`.
  - `a.hay_linea` — si el juego tiene línea propia (no se usa en
    `creditos.lua` hoy, pero queda disponible).
  - **`a.valor(clave, var, defecto)`** — si `var` no es `nil` y la
    variable de entorno correspondiente tiene un valor numérico, gana ella
    (segundo valor de retorno: `'entorno'`). Si no, mira `a.propios[clave]`
    (`'juego'`); si no, `a.defecto[clave]` (`'defecto'`); si no, el
    `defecto` interno pasado como argumento (`'interno'`).
  - **`a.frames(clave, var, defecto_frames, hz)`** — misma precedencia,
    pero: la variable de entorno se toma **tal cual, en frames** (para no
    romper las pruebas y usos antiguos que ya trabajaban en frames), y el
    valor del fichero (en segundos, propio o por defecto) se multiplica
    por `hz` (60 por defecto) y se redondea (`math.floor(v*hz + 0.5)`).

### 7.5 Flujo de datos

`config.lua` llama una vez a `AJU.leer(ruta)` y una vez a `AJU.para(tabla,
emu.romname(), os.getenv)`, y a partir de ahí todos los `ajuste(...)` y
`ajuste_frames(...)` de `config.lua` son delgados envoltorios sobre
`AJUSTES.valor(...)`/`AJUSTES.frames(...)`.

### 7.6 Trampas y decisiones no obvias

- **Los tiempos se piensan en segundos y se ejecutan en frames**, y la
  conversión vive exclusivamente aquí — es la única razón de ser de
  `a.frames` frente a `a.valor`.
- **Una variable de entorno que fija un tiempo se interpreta en frames, no
  en segundos**, aunque el fichero use segundos. Es una asimetría
  deliberada: las pruebas y los usos antiguos (antes de que existiera
  `arranque.dat`) ya pasaban frames por entorno, y cambiar esa unidad
  habría roto todos los escenarios existentes sin avisar.
- **Un nombre de juego con `=` dentro no se descarta en silencio: se
  avisa** (`r.avisos`). Es la corrección de un fallo real ya vivido: un
  editor dejó `pacman?arranque=5` con un carácter extraño en vez de un
  espacio, y ninguno de los ajustes de ese juego se aplicaba nunca, sin que
  nada lo indicara.
- **`segundos=0` desactiva la ventana entera, velocidad incluida** — esto
  no lo impone `ajustes.lua` (que simplemente devuelve 0 frames si eso es
  lo que dice el fichero), sino que es una consecuencia que `arranque.lua`
  detecta y de la que avisa explícitamente en el log (`ARRANQUE <= 0` con
  velocidad distinta de 100%).

### 7.7 API de MAME usada

Ninguna. Sólo `io.open`, `string.gmatch`/`match`/`gsub`, `tonumber`.

---

## 8. `buscar_creditos.lua`

### 8.1 Propósito

Es la herramienta que **encuentra** en qué dirección de RAM guarda un juego
concreto su contador de créditos, para poder añadir la línea correspondiente
a `creditos.dat`. El método general (por qué tres monedas y no dos, por qué
un solo START, la prueba funcional final, los filtros de ambigüedad) está
documentado a fondo en `docs/direcciones-ram.md`; aquí sólo se explica qué
hace **este script** como programa.

### 8.2 Cómo se invoca

Es un `-autoboot_script` de MAME, pero de un solo uso: se lanza una vez por
juego (normalmente desde `buscar_creditos.sh`, que recorre la lista
completa de sets), imprime **una línea** con el resultado por `print()`, y
termina la máquina con `manager.machine:exit()`. No se usa nunca en la
cabina en marcha — no tiene ni concepto de "monedero" ni de "aviso al
salir": su única salida es esa línea de texto.

Variable de entorno: `GA_BUSCA_ESPERA` (defecto `45` frames) — cuánto se
espera entre cada paso del guion (pulsar, esperar, comprobar) para dar
tiempo a que la RAM refleje el cambio.

### 8.3 Recorrido de la ejecución

1. Calcula `juego = emu.romname()` y define `decir(txt)` para imprimir
   siempre con el prefijo `CREDITOS juego=<juego> ...`, que es lo que el
   script de shell que recorre la lista completa sabe parsear.
2. Recopila **todos** los procesadores con espacio `'program'`
   (`manager.machine.devices`), no sólo `:maincpu`, y los ordena con
   `:maincpu` primero (si el contador vive en dos sitios, se prefiere el de
   la CPU principal).
3. Si no hay ningún procesador con espacio de programa, imprime
   `estado=sin-cpu` y sale.
4. Construye la lista de **bloques de RAM** a vigilar: recorre
   `sp.map.entries` de cada CPU, quedándose con los tramos cuyo
   `read.handlertype` o `write.handlertype` sea `'ram'` (con un tope de
   256 KiB por tramo, para no vigilar bloques absurdamente grandes), y de
   paso anota en `base_de_share` la dirección de arranque de cualquier
   *share* referenciado desde el mapa. Luego recorre
   `manager.machine.memory.shares` y añade como bloque cualquier *share*
   del que se conozca su dirección base (los que no aparecen en ningún
   mapa de ninguna CPU no se pueden traducir a una dirección útil para
   `creditos.dat`, así que se descartan).
5. Busca los campos de entrada `COIN1` y `START1` con `campo_de(token)`
   (idéntico patrón que `buscar_moneda()` de `creditos.lua`: por tipo, no
   por nombre). Si falta cualquiera de los dos, sale con
   `estado=sin-moneda` / `estado=sin-start`.
6. Define `instantanea()` — una foto completa de todos los bytes de todos
   los bloques vigilados, como una tabla `"bloque|offset" -> valor` — y
   `traducir(clave)` para volver de esa clave a una dirección real más
   CPU/share.
7. El guion (`GUION`) es una secuencia fija de 5 pasos: moneda, moneda,
   moneda, "marcar" (sin botón), START. Una máquina de estados dirigida por
   `GA_BUSCA = emu.add_machine_frame_notifier(...)` avanza un paso cada
   `ESPERA` frames (esperando primero a que se suelte cualquier botón que
   se hubiera pulsado, con un pulso fijo de 8 frames). En cada transición
   de paso se toma una nueva `instantanea()` y se filtran los `deltas`
   candidatos según la etapa:
   - `'primera'`: cualquier byte cuya subida esté entre 1 y `MAX_DELTA` (4)
     se convierte en candidato, y esa subida se recuerda como su "crédito
     por moneda".
   - `'sube'` (dos veces): sólo sobreviven los candidatos cuya subida en
     esta moneda coincide **exactamente** con la de la anterior.
   - `'marcar'`: a todos los candidatos supervivientes se les escribe el
     mismo valor distintivo (`ESCRIBO = 7`).
   - `'responde'`: tras el único START, sólo sobreviven los candidatos cuyo
     valor bajó a `ESCRIBO-1` o `ESCRIBO-2` (uno o dos créditos gastados) —
     es la prueba funcional: demuestra que el juego de verdad *lee* ese
     byte para decidir si empieza la partida, no que simplemente cambió de
     valor por casualidad.
8. Al terminar el guion, se filtran los `deltas` supervivientes exigiendo
   que la **foto inicial** de ese byte fuera 0 (la placa arranca sin
   créditos; lo que empezó en otro valor es otra cosa), se eliminan
   duplicados exactos (mismo byte visto por dos vías — mapa y share — no es
   ambigüedad), y se ordenan (con las direcciones que parecen de vídeo o de
   color al final, por si acaso, y si no por dirección numérica).
   - Si no queda ninguno: `estado=ninguno-responde`.
   - Si quedan más de 4, o pertenecen a más de una CPU distinta:
     `estado=demasiados candidatos=...` (algo se coló, mejor no
     apuntar nada).
   - Si no: se imprime la línea final con `cpu`, `espacio=program`, las
     direcciones unidas por `+` (todas las copias que respondieron, porque
     el juego puede mantener varias a la vez y pintar desde cualquiera),
     `creditos_por_moneda` y `copias` (cuántas direcciones distintas
     confirmaron).
9. Sea cual sea el resultado, `manager.machine:exit()` termina la máquina.

### 8.4 API de MAME usada

- `emu.romname()`.
- `emu.add_machine_frame_notifier(fn)`.
- `manager.machine.devices` — todos los dispositivos de la máquina, para
  encontrar los que tienen `.spaces['program']`.
- `dev.spaces['program']` / `sp:read_u8(dir)` / `sp:write_u8(dir, v)`.
- `sp.map.entries` — tramos del mapa de memoria de un espacio, con
  `.address_start`, `.address_end`, `.read.handlertype`,
  `.write.handlertype`, `.share`.
- `manager.machine.memory.shares` — tabla de *shares* de memoria por
  nombre, cada uno con `.size` y `read_u8`/`write_u8`.
- `manager.machine.ioport:token_to_input_type(token)` / `.ports` /
  `port.fields` / `campo.type` / `campo:set_value(1|0)`.
- `manager.machine:exit()`.

---

## 9. `volcar.lua`

### 9.1 Propósito

Lee de la RAM el bloque de bytes que `hiscore.dat` de MAME declara para un
juego (dirección + longitud) y lo imprime en hexadecimal por `print()`.
Sirve para **rescatar** la tabla de puntuaciones de fábrica de un juego que
nadie ha jugado todavía, porque el plugin `hiscore` de MAME sólo escribe su
fichero `.hi` cuando la tabla en RAM **cambia** respecto a como estaba al
arrancar — un juego virgen no genera nunca ese fichero, y sin datos no hay
ni forma de deducir el formato de la tabla ni de tener la referencia "de
fábrica" para descartar nombres ficticios más adelante (ver `puntajes.py`,
fuera del alcance de este documento).

### 9.2 Cómo se invoca

`-autoboot_script` de un solo uso, pensado para lanzarse a mano o desde un
script externo (`puntajes.py --fabrica`, no documentado aquí) con estas
variables de entorno:

- `GA_D_BLOQUES` — especificación de qué volcar, formato
  `"cpu,espacio,dir_hex,largo_hex;cpu,espacio,dir_hex,largo_hex;..."`
  (varios bloques separados por `;`, para juegos cuya tabla de
  puntuaciones está repartida en más de un sitio).
- `GA_D_FRAME` — en qué frame volcar (defecto `2400`, para dar tiempo a
  que la placa termine de arrancar y, si el plugin `hiscore` está activo,
  a que reponga la tabla de fábrica en la RAM).

### 9.3 Recorrido de la ejecución

Un único `emu.add_machine_frame_notifier` cuenta frames; al llegar
exactamente a `CUANDO` (no antes ni después — comparación de igualdad, no
de "mayor o igual"), recorre cada especificación en `GA_D_BLOQUES`
separada por `;`, la parte con un patrón en cuatro grupos
(`cpu`, `espacio`, `dir`, `largo`), y resuelve el espacio de memoria: si el
segundo campo es del tipo `"<nombre>/share"`, usa
`manager.machine.memory.shares[nombre]`; si no, usa
`manager.machine.devices[':' .. cpu].spaces[espacio]` — el mismo convenio
que ya vimos en `memoria.lua` y que copia literalmente el que usa el
plugin `hiscore` de MAME (`init.lua:129`, según el comentario). Lee byte a
byte con `sp:read_u8(base+i)` y los concatena en hexadecimal de dos
dígitos. Imprime una única línea `[volcado] <hex...>` de todos los bloques
concatenados, hace `io.stdout:flush()` (para que la salida no se quede en
el búfer si algo mata el proceso justo después) y sale con
`manager.machine:exit()`.

### 9.4 API de MAME usada

- `emu.add_machine_frame_notifier(fn)`.
- `manager.machine.memory.shares[nombre]` / `manager.machine.devices[tag]`
  / `.spaces[espacio]` / `sp:read_u8(dir)`.
- `manager.machine:exit()`.

---

## 10. `poner_1c1c.lua`

### 10.1 Propósito

Pasada de configuración de un solo uso: deja el DIP de tarifa de un juego
en 1 moneda = 1 crédito, de una vez, para que **desde el primer arranque**
(no sólo desde el segundo, como hace la compensación de `creditos.lua`
dentro de una partida) el número de créditos que ve el frontend sea exacto.

### 10.2 Cómo se invoca

`-autoboot_script` de un solo uso, normalmente lanzado desde
`poner_1c1c.sh` recorriendo la lista completa de juegos. Carga
`tarifa.lua` con `dofile` (resolviendo `MI_DIR` con
`debug.getinfo(1, 'S').source`, igual que `creditos.lua`) y reutiliza
íntegramente su análisis — no repite ninguna lógica de interpretación de
DIP.

No tiene variables de entorno propias.

### 10.3 Recorrido de la ejecución

1. `T.buscar_dip()`. Si no hay DIP de tarifa: `estado=sin-dip` y termina
   (el chunk simplemente hace `return`, no hay `manager.machine:exit()`
   explícito en este script — MAME sigue corriendo la máquina
   normalmente tras el autoboot, a diferencia de `buscar_creditos.lua` y
   `volcar.lua`, que sí fuerzan la salida).
2. `T.ajuste_actual(dip)` da el texto actual; si `T.partir(antes)` dice que
   es partida gratis, se respeta sin tocar nada:
   `estado=respeto-gratis`.
3. `T.valor_1c1c(dip)`; si no hay opción de 1C/1C en este juego,
   `estado=sin-opcion`.
4. Si el DIP ya está en ese valor, `estado=ya-estaba`.
5. Si no, se escribe `dip.campo.user_value = valor` y se informa
   `estado=cambiado`, con el texto de antes y de después.

Cada rama termina llamando a `decir(estado, antes, ahora)`, que construye
una línea `1C1C juego=<juego> estado=<estado> antes=[...] ahora=[...]`
(los campos `antes`/`ahora` son opcionales, sólo se añaden si se pasan).

### 10.4 Flujo de datos

Es un consumidor directo de `tarifa.lua`, con exactamente la misma
secuencia de llamadas que usa `fijar_1c1c()` dentro de `creditos.lua`, pero
como programa autónomo en vez de como parte de la lógica de arranque de
cada partida.

### 10.5 Trampas y decisiones no obvias

- **No toca las partidas en modo gratis.** Si alguien puso el juego en
  `Free Play` a propósito, este script lo respeta explícitamente
  (`estado=respeto-gratis`) en vez de sobreescribirlo.
- **El cambio no afecta a la partida en la que se ejecuta este mismo
  script** (la placa ya leyó la tarifa vieja al arrancar), pero sí a
  **todos los arranques siguientes**, porque MAME persiste `user_value` de
  un DIP en el `.cfg` del juego al salir.

### 10.6 API de MAME usada

Ninguna directamente (`emu.romname()` para el nombre del juego); todo lo
demás pasa por `tarifa.lua`, que sí llama a `manager.machine.ioport`.

---

## 11. Los scripts de `pruebas/`

Los `prueba_*.lua` son programas de consola: cargan el módulo con
`dofile('../X.lua')`, prueban casos con datos inventados (nunca arrancan
MAME) y salen con `os.exit(0)` o `os.exit(1)`. `correr.sh` los encadena.

- **`prueba_ajustes.lua`** — `ajustes.lua`: lectura, precedencia
  entorno/juego/defecto/interno, segundos→frames (y que el entorno NO se
  convierta), basura en el fichero, el aviso por línea sin separador, y los
  ajustes `nvram`, `velocidad`/`segundos`, `negro`, `indicador`.
- **`prueba_aviso.lua`** — `aviso.lua`: la cuenta de lo que hay dentro, el
  tope del consumo (un START ignorado no gasta), que entrar a mirar no
  moleste, frenar/confirmar/cancelar/rendirse, que sin dirección el aviso no
  se escape (`7b`), el rebote de salir (`7c`), el texto, la lectura exacta, y
  la combinación de confirmación (`13` a `13f`).
- **`prueba_cerrojo.lua`** — `cerrojo.lua`: abierto con la placa lista,
  cerrado mientras arranca, cerrado con la máquina llena y abierto al gastar,
  `bloquear` sólo en el cambio de estado, y que sin opciones no reviente.
- **`prueba_memoria.lua`** — `memoria.lua`: la tabla `creditos.dat`
  (comentarios, `(cheat)`, `bcd`, copias con `+`), el reparto de subidas y
  bajadas, que un reset no se cobre, lecturas que fallan, el asentamiento, el
  barrido al asentarse, y `M.acceso` (BCD, dos dígitos, copias,
  complemento) contra un espacio de mentira.
- **`prueba_pulsador.lua`** — el pulsador de `entradas.lua`: flancos y no
  frames, el antirrebote, y que sin antirrebote se comporte igual que antes.
  (Sustituye a la vieja `prueba_monedero.lua`.)
- **`prueba_tarifa.lua`** — imprime `ok`/`FALLO` por caso: `M.partir` contra
  textos reales (las tres formas, `Free Play` y textos que no son tarifa) y
  `M.con_premio`. No prueba `M.buscar_dip` ni `M.valor_1c1c`, que necesitan
  un campo de MAME.
- **`globales.sh`** — `luac -l` sobre cada `.lua` y compara los accesos a
  globales con una lista de permitidas. Caza el fallo mudo de partir un
  fichero: una local que pasó a otro módulo se lee como global `nil`. Las
  `GA_*` sólo se admiten en los scripts de autoboot (sección 1.3).
- **`rescate.lua`** — disparador de `rescate.sh`: en el frame `GA_D_FRAME`
  cambia el último byte de cada bloque de `GA_D_BLOQUES` para que el plugin
  `hiscore` crea que la tabla cambió y escriba su `.hi`.
- **`integracion/estado_final.lua`** — carga `creditos.lua` y en el frame
  `GA_EF_FRAME` imprime `throttled`, `throttle_rate`, `system_mute` y los
  códigos de la secuencia de `COIN1`. Comprueba que los deshaceres dejan todo
  bien en un juego que reinicia la placa (Elevator Action, escenario 10 de
  `aviso_mame.sh`).
- **`integracion/mame_con_captura.lua`** — el envoltorio de `aviso_mame.sh`:
  carga `creditos.lua`, saca una captura (`GA_SNAP`/`GA_SNAP_FRAMES`) y finge
  la moneda del jugador (`GA_PRUEBA_MONEDA`, sustituyendo
  `GA_ESTADO.pulso_moneda.leer` **y** pulsando la entrada de verdad, para que
  el juego conceda el crédito), la tecla de salir y START. Fingir la lectura
  no es una pulsación física: la de verdad se probó aparte con XTEST.

---

## 12. Apéndice: chuleta de la API Lua de MAME

Resumen de todas las llamadas de la API de MAME que aparecen en estos
scripts, en un solo sitio, para no tener que ir fichero por fichero:

**Ciclo de vida y frames**
- `emu.romname()` — nombre del set en marcha.
- `emu.time()` — segundos *emulados* transcurridos.
- `emu.add_machine_frame_notifier(fn)` → objeto con `:unsubscribe()`;
  llama a `fn` una vez por fotograma **emulado** (no de reloj de pared).
- `emu.add_machine_stop_notifier(fn)` — se llama cuando la máquina se
  detiene.
- `emu.register_frame_done(fn)` — llama a `fn` tras renderizar cada frame;
  **acumula** suscripciones sin forma de quitarlas (hay que registrar un
  único envoltorio permanente, protegido con una global, y variar lo que
  ese envoltorio hace por dentro).
- `emu.input_seq(seq_opcional)` — crea una copia independiente de una
  secuencia de entrada, o una vacía si no se pasa nada.
- `manager.machine:exit()` — termina la máquina en marcha.
- `debug.getinfo(1, 'S').source` — ruta (con `@` delante) del propio script
  en ejecución; con un patrón se saca el directorio para `dofile` de los
  módulos vecinos.

**Entradas (ioport)**
- `manager.machine.ioport:token_to_input_type(token)` → *tupla*
  `(tipo, jugador)`. Traduce texto (`'COIN1'`, `'START1'`, `'UI_CANCEL'`...)
  a un identificador interno de tipo de entrada.
- `manager.machine.ioport.ports` — todos los puertos de la máquina,
  indexados por etiqueta interna (p.ej. `:IN0`).
- `port.fields` — campos de un puerto, indexados por **nombre ya
  traducido** al idioma de la interfaz (por eso nunca se busca por nombre,
  siempre por `campo.type`).
- `campo.type` / `campo.type_class` — el tipo de entrada; `type_class`
  distingue, entre otros, `'dipswitch'`.
- `campo:set_value(1|0)` — fuerza el valor digital. **Es un OR con el
  estado físico real** (`m_digital_value || seq_pressed(seq())` en el
  código C++ de MAME): `set_value(1)` fuerza a pulsado, pero
  `set_value(0)` **no** bloquea el mando físico si alguien lo tiene pulsado
  de verdad. Para bloquear un control de verdad hace falta vaciar su
  secuencia de entrada, no su valor.
- `campo:input_seq('standard')` — secuencia **efectiva** ahora mismo, con
  `.length` (cuántos códigos la componen; 0 = sin secuencia = no puede
  activarse nunca).
- `campo:default_input_seq('standard')` — la secuencia **por defecto**
  configurada (distinta de la efectiva si el `.cfg` del juego o del
  usuario trae una propia).
- `campo:set_default_input_seq('standard', seq)` — cambia la secuencia por
  defecto. **No** se persiste en el `.cfg` del juego (a diferencia de
  `set_input_seq`/`set_type_seq`, que sí lo hacen y por eso no se usan para
  el cerrojo). `seq()` (la efectiva) cae en `defseq()` **sólo si** la
  secuencia activa es la de por defecto; si el juego trae una secuencia
  propia cargada en `live().seq`, cambiar el defecto no tiene ningún
  efecto visible — de ahí que el cerrojo compruebe siempre que "surtió
  efecto" releyendo la longitud tras aplicarlo.
- `campo.settings` — tabla `valor_numérico -> texto` de las opciones de un
  DIP switch.
- `campo.user_value` — el valor actualmente puesto en un DIP; se lee y se
  escribe, y MAME lo persiste en el `.cfg` del juego al salir.
- `manager.machine.input:seq_pressed(seq)` — si una secuencia de entrada
  concreta está pulsada a nivel físico ahora mismo.
- `manager.machine.ioport:type_pressed(tipo)` — atajo para leer
  directamente la tecla física asociada a un *tipo* de entrada de interfaz
  (se usa para `UI_CANCEL`, `START1`, `START2`).
- `manager.machine.uiinput:reset()` — pone todos los eventos de UI en
  `SEQ_PRESSED_RESET`; el código de MAME que procesa esos eventos, que
  corre **después** en el mismo frame, no los vuelve a marcar como
  pulsados mientras la tecla física siga pulsada. Es el mecanismo para
  "tragarse" una pulsación de UI sin tocar ningún mapeo.
- `manager.machine.input:code_from_token(token)` /
  `:code_to_token(codigo)` / `:code_pressed(codigo)` — leer una tecla
  **cruda** del teclado (o cualquier dispositivo), sin pasar por el
  ioport del juego ni por la UI de MAME. `code_from_token` no falla con un
  token inválido: hay que comprobar la vuelta con `code_to_token` para
  detectar un error de escritura.

**Memoria**
- `manager.machine.devices[tag]` — un dispositivo de la máquina (una CPU,
  normalmente) por su etiqueta (p.ej. `:maincpu`).
- `dev.spaces[espacio]` — un espacio de direcciones de ese dispositivo
  (`'program'`, `'data'`...).
- `sp:read_u8(dir)` / `sp:write_u8(dir, valor)` — leer/escribir un byte.
- `sp.map.entries` — los tramos declarados del mapa de memoria de ese
  espacio: cada uno con `.address_start`, `.address_end`,
  `.read.handlertype`/`.write.handlertype` (`'ram'`, `'rom'`,
  `'delegate'`, `'port'`...) y `.share` (el nombre del *share* que ocupa
  ese tramo, si lo hay).
- `manager.machine.memory.shares` — tabla de bloques de memoria
  compartidos por nombre; cada uno con `.size` y los mismos
  `read_u8`/`write_u8`. Algunos contadores de créditos (Missile Command)
  sólo son accesibles así, porque su CPU no expone ese tramo como `'ram'`
  en el mapa.

**Vídeo y sonido**
- `manager.machine.video.throttled` — si el emulador respeta el reloj real
  (se lee y se escribe).
- `manager.machine.video.throttle_rate` — el factor de velocidad cuando
  `throttled` está activo (1.0 = normal, 2.0 = el doble...).
- `manager.machine.video.frameskip` — cuántos fotogramas se saltan de
  render por cada uno que se pinta (0 = todos; el máximo, 11, es "la otra
  mitad" del *fast forward*, que emula todo pero pinta poco).
- `manager.machine.sound.system_mute` — silenciar/activar el sonido.
- `manager.machine.video:begin_recording(ruta, 'avi')` /
  `:end_recording()` — empezar/terminar una grabación de vídeo (con
  sonido incluido) a partir del fotograma actual, sin tener que grabar
  desde el arranque.
- `manager.machine.screens` — tabla de pantallas de la máquina;
  `scr:snapshot(ruta)` guarda una imagen fija del contenido de **esa
  pantalla** (no incluye ninguna capa de interfaz dibujada aparte).
- `manager.machine.render.ui_container` — el contenedor de dibujo de la
  interfaz de MAME, en coordenadas 0..1 **sin rotar** con la orientación
  del juego (a diferencia del contenedor de una pantalla concreta, que sí
  rota — por eso el texto superpuesto se pinta aquí y no sobre la
  pantalla).
- `contenedor:draw_box(x0, y0, x1, y1, color_borde, color_relleno)` /
  `contenedor:draw_text(x, y, texto, color)` (con `x` = `'center'` para
  centrar horizontalmente) — primitivas de dibujo, colores en formato
  `0xAARRGGBB`.
- `manager.ui:get_string_width(texto)` / `manager.ui.line_height` — medir
  un texto en las mismas coordenadas 0..1 del contenedor de interfaz, para
  ajustar el tamaño de una caja de fondo al contenido real.

**Opciones de MAME**
- `manager.machine.options.entries['nvram_save']:value(false)` — apaga el
  guardado de NVRAM al salir, para la partida en curso (no afecta a la
  carga de una NVRAM ya existente).

---

*Fin del documento.*
