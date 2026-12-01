#!/bin/bash
# Prueba del cuadro de aviso dentro de GroovyMAME de verdad.
#
# La tecla de salir y el start se fingen sustituyendo las funciones que
# creditos.lua usa para leerlas (integracion/mame_con_captura.lua). Ojo con el
# limite de esa simulacion: la tecla fingida alimenta nuestra maquina de
# estados, pero no es una pulsacion real, asi que en el caso "no avisar" no se
# puede comprobar que MAME salga, solo que NO frenamos la salida. Salir es
# comportamiento propio de MAME, que no tocamos.
#
# Como se sabe si la partida siguio o no: el envoltorio saca una captura en el
# frame GA_SNAP_FRAMES. Si MAME salio antes, esa linea no aparece en el log.
set -u

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$AQUI/../comun.sh"     # preparar_mame, rompath_de
preparar_mame
ROMPATH="$( rompath_de "$MAME_BIN" )"
JUEGO="${JUEGO:-pacman}"

T=$(mktemp -d /tmp/aviso-mame.XXXXXX)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/mamecfg" "$T/nvram"
cp "$HOME/.mame/cfg/$JUEGO.cfg" "$HOME/.mame/cfg/elevator.cfg" "$HOME/.mame/cfg/tapper.cfg" "$T/mamecfg/" 2>/dev/null || true

fallos=0
# Con -autoboot_delay 0 el script arranca en el frame 0 (es lo que cierra la
# ventana de creditos gratis), asi que los frames de la simulacion van 360 mas
# adelante para que el juego este igual de arrancado que antes.
FRAME_CORTE=760

# Los ficheros de ~/.attract, APAGADOS: si no, una prueba en la cabina moveria
# el rele del monedero de verdad y apuntaria monedas falsas en monedas.log (los
# ingresos del panel). Tambien la tarifa global: con el free play puesto en la
# cabina, los escenarios no medirian lo que dicen.
APAGADOS=( GA_MONEDERO_SWITCH=off GA_CREDITOS_JUEGO=off GA_AVISO_LED=off
	GA_PANEL_CMD=off GA_MONEDAS_LOG=off GA_JUEGO_ACTUAL=off GA_BOTONES_JUEGO=off
	GA_TARIFA_GLOBAL=off )

correr() {  # $1 = nombre, resto = variables
	local n=$1; shift
	# GA_AVISO_COMBO=0: estos escenarios confirman la salida con dos pulsaciones
	# de salir (GA_PRUEBA_SALIR), no con la combinacion arriba-abajo-izq-der (que
	# se prueba aparte, sin MAME, en prueba_aviso.lua). Aqui se mide la
	# integracion con MAME: frenar, comerse la tecla, leer la RAM.
	( cd "$MAME_DIR" && env "${APAGADOS[@]}" GA_AVISO_COMBO=0 "$@" GA_VERBOSO=1 GA_SNAP="$T/$n.png" GA_SNAP_FRAMES=$FRAME_CORTE \
		xvfb-run -a "$MAME_BIN" "$JUEGO" -rompath "$ROMPATH" -cfg_directory "$T/mamecfg" \
		-nvram_directory "$T/nvram" -snapshot_directory "$T" -video soft -sound none -nothrottle -noswitchres \
		-window -resolution 640x480 -seconds_to_run 16 -keyboardprovider none -joystickprovider none \
		-autoboot_script "$AQUI/integracion/mame_con_captura.lua" -autoboot_delay 0 \
		> "$T/$n.log" 2>&1 )
}

comprobar() { # nombre, condicion, detalle
	if [ "$2" = "1" ]; then echo "  ok   $1"; else echo "  FALLO $1  ($3)"; fallos=$((fallos+1)); fi
}

tiene() { grep -q "$2" "$T/$1.log" && echo 1 || echo 0; }
sigue() { grep -q '\[prueba\] captura' "$T/$1.log" && echo 1 || echo 0; }

echo "# 1. el jugador mete monedas y luego sale: se le avisa"
correr frena GA_PRUEBA_MONEDA=460,500 GA_PRUEBA_SALIR=610
comprobar "las dos monedas entran" \
	"$([ "$(grep -c 'entra en la maquina' "$T/frena.log")" = "2" ] && echo 1 || echo 0)" \
	"$(grep -c 'entra en la maquina' "$T/frena.log") entradas"
comprobar "frena la salida" "$(tiene frena 'salida frenada')" "ver log"
# Pacman esta en creditos.dat, asi que el numero sale de su RAM y el aviso lo
# AFIRMA ("quedan"). Sin direccion diria "no se puede saber cuantos quedan".
comprobar "y cuenta lo que hay dentro" "$(tiene frena 'quedan 2 creditos')" "ver log"
comprobar "la partida no se corta" "$(sigue frena)" "MAME salio"

echo "# 2. segunda pulsacion: sale de verdad"
correr confirma GA_PRUEBA_MONEDA=460 GA_PRUEBA_SALIR=610,670
comprobar "confirma la salida" "$(tiene confirma 'salida confirmada')" "ver log"
comprobar "y MAME se cierra" "$([ "$(sigue confirma)" = "0" ] && echo 1 || echo 0)" "seguia corriendo"

echo "# 3. START cancela y se sigue jugando"
correr cancela GA_PRUEBA_MONEDA=460 GA_PRUEBA_SALIR=610 GA_PRUEBA_START=650
comprobar "el jugador sigue jugando" "$(tiene cancela 'sigue jugando')" "ver log"
comprobar "la partida continua" "$(sigue cancela)" "MAME salio"

echo "# 4. si nadie contesta, el cuadro se rinde y NO sale"
correr espera GA_PRUEBA_MONEDA=460 GA_PRUEBA_SALIR=610 GA_AVISO_ESPERA=60
comprobar "el cuadro se quita solo" "$(tiene espera 'nadie contesta')" "ver log"
comprobar "sin salir" "$(sigue espera)" "MAME salio"

echo "# 5. entrar a mirar un juego y salir: no molestar"
correr mirar GA_PRUEBA_SALIR=610
comprobar "no aparece ningun aviso" "$([ "$(tiene mirar 'salida frenada')" = "0" ] && echo 1 || echo 0)" "aviso indebido"

echo "# 6. la maquina llena cierra el boton de moneda"
# limite=2: la tercera moneda ya no cabria. Ojo con el alcance: la moneda
# fingida pulsa ademas la entrada con set_value, que salta el cerrojo, asi que
# el juego SI recibe las monedas rechazadas; lo que se mide es nuestra cuenta.
correr lleno GA_LIMITE=2 GA_PRUEBA_MONEDA=460,500,540,580
comprobar "entran dos monedas" \
	"$([ "$(grep -c 'entra en la maquina' "$T/lleno.log")" = "2" ] && echo 1 || echo 0)" \
	"$(grep -c 'entra en la maquina' "$T/lleno.log") entradas"
comprobar "y se cierra el boton" "$(tiene lleno 'la maquina esta llena: boton de moneda cerrado')" "ver log"
comprobar "las otras dos se rechazan por llena" \
	"$([ "$(grep -c 'ya tiene sus 2 creditos' "$T/lleno.log")" = "2" ] && echo 1 || echo 0)" \
	"$(grep -c 'ya tiene sus 2 creditos' "$T/lleno.log") rechazos"

echo "# 6c. el jugador pillo: pulsar la moneda nada mas arrancar"
# Reproduce el agujero que encontro Eloy. Con -autoboot_delay 6 el script no
# existia durante los primeros 6 segundos y esas monedas eran gratis. Ahora el
# cerrojo se monta en el frame 0.
#
# Ojo con el alcance de la simulacion: la moneda fingida llama ademas a
# set_value(), que salta la secuencia vacia del cerrojo. O sea que esto prueba
# la SEGUNDA red (la limpieza al asentarse), que es justo la que hace falta si
# alguna moneda se colara de verdad.
correr pillo GA_PRUEBA_MONEDA=5,25,45,65
comprobar "el cerrojo ya esta puesto en el frame 0" \
	"$(tiene pillo 'cerrojo puesto')" "ver log"
comprobar "las cuatro pulsaciones se rechazan" \
	"$([ "$(grep -c 'moneda rechazada' "$T/pillo.log")" = "4" ] && echo 1 || echo 0)" \
	"$(grep -c 'moneda rechazada' "$T/pillo.log") rechazos"
comprobar "no entra ni un credito en la cuenta" \
	"$([ "$(grep -c 'entra en la maquina' "$T/pillo.log")" = "0" ] && echo 1 || echo 0)" \
	"$(grep -c 'entra en la maquina' "$T/pillo.log") entradas"
comprobar "el arranque los cubre enteros" \
	"$(tiene pillo 'arranque terminado')" "ver log"

echo "# 6e. pulsar durante el arranque no cuenta"
# El segundo agujero que cerro la idea de Eloy: durante su test de RAM/ROM la
# placa IGNORA las monedas, asi que cobrarlas seria cobrar por nada.
correr arranque GA_PRUEBA_MONEDA=30,60,90
comprobar "la maquina arranca con el boton cerrado" \
	"$(tiene arranque 'la maquina esta arrancando: boton de moneda cerrado')" "ver log"
comprobar "las pulsaciones del arranque se rechazan" \
	"$([ "$(grep -c 'todavia esta arrancando' "$T/arranque.log")" = "3" ] && echo 1 || echo 0)" \
	"$(grep -c 'todavia esta arrancando' "$T/arranque.log") rechazos"
comprobar "ninguna entra en la maquina" \
	"$([ "$(grep -c 'entra en la maquina' "$T/arranque.log")" = "0" ] && echo 1 || echo 0)" \
	"$(grep -c 'entra en la maquina' "$T/arranque.log") entradas"
comprobar "y luego se abre solo" \
	"$(tiene arranque 'arranque terminado')" "ver log"

echo "# 6d. la moneda metida mientras la placa se asienta NO se le quita"
# SIN arranque tapado y con asentamiento largo, para que la moneda caiga en la
# ventana en la que el boton ya esta abierto pero la RAM aun no es de fiar. Con
# arranque tapado esto no puede pasar: ahi el boton esta cerrado y el barrido va
# justo al terminar.
correr pronto GA_PRUEBA_MONEDA=420 GA_ARRANQUE=0 GA_ASENTAR=600
comprobar "la moneda entra aunque sea pronto" \
	"$(tiene pronto 'entra en la maquina')" "ver log"
comprobar "y la limpieza le respeta su credito" \
	"$([ "$(tiene pronto 'solo 0 estan pagados')" = "0" ] && echo 1 || echo 0)" \
	"$(grep 'estan pagados' "$T/pronto.log" | head -1)"

echo "# 6f. el barrido quita lo que la maquina traiga sin pagar"
# Sin arranque tapado a proposito: asi la RAM de Pac-Man todavia tiene su
# patron del test (176) cuando se asienta el contador, que es justo el caso que
# el barrido tiene que limpiar (creditos colados, o la NVRAM de antes).
correr barrido GA_ARRANQUE=0 GA_ASENTAR=180
comprobar "encuentra creditos sin pagar" \
	"$(tiene barrido 'estan pagados')" "$(grep 'estan pagados' "$T/barrido.log" | head -1)"

echo "# 6g. si la placa no recoge la moneda, no se cuenta"
correr devuelve GA_ARRANQUE=0 GA_PRUEBA_MONEDA=200
comprobar "la moneda se cuenta al meterla" \
	"$(tiene devuelve 'entra en la maquina')" "ver log"
comprobar "el juego no la recoge y se descuenta" \
	"$(tiene devuelve 'no recogio')" "$(grep 'recogio' "$T/devuelve.log" | head -1)"

echo "# 7. GA_AVISO=0 lo desactiva del todo"
correr apagado GA_AVISO=0 GA_PRUEBA_MONEDA=460 GA_PRUEBA_SALIR=610
comprobar "el aviso no se monta" "$([ "$(tiene apagado 'aviso de creditos dentro')" = "0" ] && echo 1 || echo 0)" "seguia activo"
comprobar "y no frena nada" "$([ "$(tiene apagado 'salida frenada')" = "0" ] && echo 1 || echo 0)" "freno la salida"

echo "# 8. si el juego esta en creditos.dat, los creditos se leen de su RAM"
correr memoria GA_PRUEBA_MONEDA=460 GA_PRUEBA_START=560
comprobar "lee el contador de la RAM" "$(tiene memoria 'creditos leidos de la memoria del juego')" \
	"$JUEGO no esta en creditos.dat?"
comprobar "y el consumo sale de ahi, no de una estimacion" \
	"$(tiene memoria 'el juego se lleva 1 credito (contador en')" "ver log"

echo "# 10. un juego que reinicia la placa deja el emulador como estaba"
# elevator se reinicia durante el arranque y MAME relanza el autoboot. Sin
# cuidado, la segunda ejecucion guardaba como "original" lo que dejo la primera
# (freno ya quitado, moneda ya bloqueada) y lo restauraba al terminar: el
# emulador se quedaba sin freno y el boton de moneda muerto.
( cd "$MAME_DIR" && env "${APAGADOS[@]}" GA_VERBOSO=1 \
	xvfb-run -a "$MAME_BIN" elevator -rompath "$ROMPATH" -cfg_directory "$T/mamecfg" \
	-nvram_directory "$T/nvram" -video none -sound none -noswitchres -seconds_to_run 40 \
	-keyboardprovider none -joystickprovider none \
	-autoboot_script "$AQUI/integracion/estado_final.lua" -autoboot_delay 0 \
	> "$T/reinicio.log" 2>&1 )
comprobar "el script se ejecuta dos veces" \
	"$([ "$(grep -c 'encontrado COIN1' "$T/reinicio.log")" -ge "2" ] && echo 1 || echo 0)" \
	"$(grep -c 'encontrado COIN1' "$T/reinicio.log") veces"
comprobar "y lo detecta" "$(tiene reinicio 'la placa se reinicio')" "ver log"
comprobar "el emulador vuelve a su velocidad" \
	"$(grep -q '\[final\] throttled=true' "$T/reinicio.log" && echo 1 || echo 0)" \
	"$(grep '\[final\] throttled' "$T/reinicio.log")"
comprobar "y sin quedarse mudo" \
	"$(grep -q 'mute=false' "$T/reinicio.log" && echo 1 || echo 0)" \
	"$(grep '\[final\] throttled' "$T/reinicio.log")"
comprobar "el boton de moneda sigue vivo" \
	"$([ "$(grep -q '\[final\] moneda: 0 codigos' "$T/reinicio.log" && echo 1 || echo 0)" = "0" ] && echo 1 || echo 0)" \
	"$(grep '\[final\] moneda' "$T/reinicio.log")"

echo "# 11. nvram=0 evita que el juego guarde sus creditos"
# Los juegos con NVRAM arrancan con los creditos de la sesion anterior. Limpiar
# el contador no vale: el barrido llega despues de que el juego haya pintado su
# mensaje, y adelantarlo rompe el test de RAM de la placa (medido: Pac-Man no
# arrancaba hasta el frame 302 en vez del 14). La salida es no guardar la NVRAM.
mkdir -p "$T/nv"
cat > "$T/ajustes_nv.dat" <<'AJU'
defecto velocidad=0 arranque=5
tapper nvram=0
AJU
( cd "$MAME_DIR" && env "${APAGADOS[@]}" GA_VERBOSO=1 GA_AJUSTES="$T/ajustes_nv.dat" \
	xvfb-run -a "$MAME_BIN" tapper -rompath "$ROMPATH" -cfg_directory "$T/mamecfg" \
	-nvram_directory "$T/nv" -video none -sound none -nothrottle -noswitchres \
	-keyboardprovider none -joystickprovider none \
	-seconds_to_run 14 -autoboot_script "$AQUI/../creditos.lua" -autoboot_delay 0 \
	> "$T/nvram.log" 2>&1 )
comprobar "el ajuste se aplica" "$(tiene nvram 'nvram=0')" "ver log"
comprobar "y no se escribe la NVRAM" \
	"$([ -f "$T/nv/tapper/nvram" ] && echo 0 || echo 1)" "se escribio"

# y con el ajuste quitado, si se guarda
cat > "$T/ajustes_nv2.dat" <<'AJU'
defecto velocidad=0 arranque=5
AJU
( cd "$MAME_DIR" && env "${APAGADOS[@]}" GA_VERBOSO=1 GA_AJUSTES="$T/ajustes_nv2.dat" \
	xvfb-run -a "$MAME_BIN" tapper -rompath "$ROMPATH" -cfg_directory "$T/mamecfg" \
	-nvram_directory "$T/nv" -video none -sound none -nothrottle -noswitchres \
	-keyboardprovider none -joystickprovider none \
	-seconds_to_run 14 -autoboot_script "$AQUI/../creditos.lua" -autoboot_delay 0 \
	> "$T/nvram2.log" 2>&1 )
comprobar "sin el ajuste, la NVRAM si se guarda" \
	"$([ -f "$T/nv/tapper/nvram" ] && echo 1 || echo 0)" "no se escribio"

echo "# fallos=$fallos"
exit $(( fallos > 0 ))
