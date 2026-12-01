#!/bin/bash
# esperar_luces.sh - espera, con la barra de carga de GroovyArcade en pantalla, a
# que la cabina este enlazada con las luces de la Raspberry Pi.
#
# Se llama desde ~/.bash_profile justo ANTES de /opt/galauncher/startfe.sh, que
# es quien cierra la pantalla de carga (Plymouth). Asi el frontend no aparece
# hasta que las luces y el rele del monedero obedecen: si no, durante los
# primeros segundos tras encender, un juego arrancaba con la ranura cerrada.
#
# "Enlazada" = moneyBank.py tiene la conexion TCP establecida con la Pi
# (10.55.0.1:7000). No se prueba conectando: luces.py admite un solo cliente y
# echaria a moneyBank.py.
#
# Con la Pi apagada o sin cable, a los ESPERA_LUCES segundos (60) se sigue sin
# luces: la cabina tiene que arrancar igual.
LUCES="${LUCES:-10.55.0.1}"
PUERTO="${PUERTO:-7000}"
ESPERA="${ESPERA_LUCES:-60}"

enlazada() {
	[ -n "$(ss -Htn state established dst "$LUCES" "dport = :$PUERTO" 2>/dev/null)" ]
}

inicio=$SECONDS
until enlazada; do
	if [ $((SECONDS - inicio)) -ge "$ESPERA" ]; then
		logger -t esperar_luces "sin enlace con las luces tras ${ESPERA} s: arranco sin ellas"
		exit 0
	fi
	sleep 0.5
done
[ $((SECONDS - inicio)) -gt 0 ] && logger -t esperar_luces "luces enlazadas tras $((SECONDS - inicio)) s"
exit 0
