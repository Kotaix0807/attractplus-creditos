#!/bin/bash
# Busca variables GLOBALES no previstas en los .lua de creditos/.
#
# Al partir creditos.lua en modulos, el fallo tipico es MUDO: una funcion que
# usaba una local del fichero grande pasa a otro fichero, la local ya no se ve
# y Lua la lee como una global que vale nil. No hay error hasta que esa linea
# corre en una partida. luac -l lista cada acceso a _ENV, asi que basta con
# comparar los nombres contra la lista de globales que SI existen.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.."

LUAC=""
for l in luac5.4 luac; do command -v "$l" >/dev/null && { LUAC=$l; break; }; done
[ -z "$LUAC" ] && { echo "  sin luac: me lo salto"; exit 0; }

# Las de Lua, las de MAME, y las del estado que sobrevive al reinicio de placa
PERMITIDAS=" _G _ENV assert error ipairs pairs pcall xpcall print select tonumber
 tostring type next rawget rawset rawequal rawlen setmetatable getmetatable
 require dofile load loadfile collectgarbage unpack
 string table math os io debug utf8 coroutine
 manager emu "
PERMITIDAS=" $(echo $PERMITIDAS) "   # una sola linea, separada por espacios
# Las GA_* SOLO en los scripts que MAME lanza con -autoboot_script. Los modulos
# cargados con dofile tienen OTRO entorno de globales: alli GA_ESTADO vale nil
# (paso al partir creditos.lua; el estado les llega por K.estado()).
SCRIPTS=" creditos.lua buscar_creditos.lua volcar.lua poner_1c1c.lua fijar_tarifa.lua "
DEL_SCRIPT="GA_ESTADO GA_PINTOR_PUESTO GA_RESET_TARIFA GA_BUSCA GA_D_SUB"

fallos=0
for f in *.lua; do
	permitidas="$PERMITIDAS"
	case "$SCRIPTS" in *" $f "*) permitidas="$PERMITIDAS$DEL_SCRIPT " ;; esac
	malas=$( "$LUAC" -l -l -p "$f" 2>/dev/null \
		| grep -oE '[GS]ETTABUP.*_ENV "[A-Za-z_][A-Za-z0-9_]*"' \
		| grep -oE '"[A-Za-z_][A-Za-z0-9_]*"$' | tr -d '"' | sort -u \
		| while read -r g; do
			case "$permitidas" in *" $g "*) ;; *) echo "$g" ;; esac
		done )
	if [ -n "$malas" ]; then
		echo "  FALLO $f usa globales no previstas: $(echo $malas)"
		fallos=$((fallos + 1))
	fi
done
[ "$fallos" -eq 0 ] && echo "  ok    ningun .lua usa globales no previstas"
exit $(( fallos > 0 ))
