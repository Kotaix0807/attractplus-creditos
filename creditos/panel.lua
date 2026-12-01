-- panel.lua - lo que el panel web le pide a la partida en marcha.
--
-- El panel (panel/, docs/panel.md) deja ordenes en ~/.attract/panel_cmd y aqui
-- se cumplen, porque solo este Lua puede tocar la maquina:
--   salir             cerrar el juego (igual que confirmar el aviso)
--   insertar N        meter N creditos gratis en la partida
--   pulsar <control>  el joystick virtual: pulsar un boton PULSO frames
-- Y al arrancar escribe botones_juego: que botones usa el juego, para que el
-- demonio encienda esos LEDs del panel.
--
-- Uso: local P = dofile(dir .. 'panel.lua'); P.iniciar(K)
--      K = { C, log, F (ficheros.lua), E (entradas.lua), empezar_insercion,
--            cerrar_ranura_ya, estado }
local M = {}
local K

-- --- Joystick virtual del panel: pulsar cualquier control -------------------
-- El panel (docs/panel.md) manda "pulsar <control>" por panel_cmd cuando hay un
-- juego en marcha.  Aqui se traduce el control a su tipo de entrada de MAME y se
-- pulsa su campo PULSO frames, re-afirmando set_value(1) cada frame como hace
-- insertar() (set_value es un OR con la secuencia fisica, no estorba al jugador).
-- En el menu del frontend no corre este .lua: ahi lo hace el panel por teclas.
local PANEL_CTRL = {
	start1 = 'START1', start2 = 'START2',
	p1_up = 'P1_JOYSTICK_UP', p1_down = 'P1_JOYSTICK_DOWN',
	p1_left = 'P1_JOYSTICK_LEFT', p1_right = 'P1_JOYSTICK_RIGHT',
	p1_b1 = 'P1_BUTTON1', p1_b2 = 'P1_BUTTON2', p1_b3 = 'P1_BUTTON3',
	p1_b4 = 'P1_BUTTON4', p1_b5 = 'P1_BUTTON5', p1_b6 = 'P1_BUTTON6',
	p2_up = 'P2_JOYSTICK_UP', p2_down = 'P2_JOYSTICK_DOWN',
	p2_left = 'P2_JOYSTICK_LEFT', p2_right = 'P2_JOYSTICK_RIGHT',
	p2_b1 = 'P2_BUTTON1', p2_b2 = 'P2_BUTTON2', p2_b3 = 'P2_BUTTON3',
	p2_b4 = 'P2_BUTTON4', p2_b5 = 'P2_BUTTON5', p2_b6 = 'P2_BUTTON6',
}

-- Juegos de 2 jugadores SIMULTANEOS (los dos juegan a la vez): solo en estos se
-- encienden los botones de P2. En los de 2p por turnos (alternados: dkong,
-- kungfum, gng, pacman, galaga...) y en los de 1p, P2 se queda APAGADO, porque
-- iluminarlo confunde al jugador (no puede usarlo). No hay senal fiable sim/alt
-- en MAME, asi que es una lista; se amplia a mano. Nombres de set (incluye clones
-- habituales); un juego que no este aqui no enciende P2.
local P2_SIMULTANEO = {}
for _, n in ipairs({
	-- lucha 1v1
	'sf','sf2','sfiii3','ssf2t','mvsc','mk','mk2','mk3','kinst','kinst2',
	'tekken','tekken2','fatfury1','kof97','kof98','kof99','kof2000',
	'samsho','samsho2','samsho3','samsho4','samsho5',
	-- yo-contra-el-mundo en co-op / beat'em up / run&gun simultaneo
	'avsp','btoads','bublbobl','contra','doubledr','ddragon','ffight','goldnaxe',
	'mslug','mslug2','mslug3','ssriders','simpsons2p','tmnt','tmnt2po',
	'megaman','megaman2','snowbros','strhoop','rampage','mwalk',
	-- 2+ jugadores a la vez, clasicos
	'gauntlet','gaunt2','gauntlet2p','gaunt22p','joust','mario','atetris',
}) do P2_SIMULTANEO[n] = true end

-- Apunta que botones de accion de P1 EXISTEN en este juego (1..6), para que el
-- demonio los encienda en el panel. Un juego de 1 boton (p.ej. Centipede, disparo)
-- deja "1"; sin botones, fichero vacio. Una sola vez al arrancar. Sin el START.
-- Botones que el juego USA de verdad, cuando no coincide con los que la placa
-- declara (manda sobre lo declarado, para P1 y P2): mwalk declara 3 y strhoop 4
-- (el Neo Geo siempre declara A-D) pero se juegan con 2; polepos/outrun llevan
-- acelerar y frenar en los botones 1 y 2 (en MAME son pedales, no botones).
-- asteroid declara 5 pero su .cfg pone 4 en la palanca: solo dispara con el 1.
local BOTONES_USADOS = { mwalk = 2, strhoop = 2, polepos = 3, outrun = 3, asteroid = 1 }

function M.iniciar(contexto) K = contexto end

-- Apunta que botones de accion EXISTEN en este juego (1..6), para el demonio.
-- Un juego de 1 boton deja "1"; sin botones, fichero vacio. Sin el START.
-- P2 se marca 'p2:N' y SOLO en juegos simultaneos (P2_SIMULTANEO): en 2p por
-- turnos y en 1p iluminar P2 confunde. Un demonio viejo ignora los 'p2:'.
function M.escribir_botones()
	local C = K.C
	if not C.BOTONES_JUEGO then return end
	local usados = {}
	local n_fijo = BOTONES_USADOS[C.ROM]
	local function marcar(jugador, prefijo)
		for i = 1, 6 do
			if (n_fijo and i <= n_fijo) or (not n_fijo and K.E.campo(jugador .. '_BUTTON' .. i)) then
				usados[#usados + 1] = prefijo .. i
			end
		end
	end
	marcar('P1', '')
	if P2_SIMULTANEO[C.ROM] then marcar('P2', 'p2:') end
	K.F.escribir(C.BOTONES_JUEGO, table.concat(usados, ' '))
	K.log('botones del juego para el panel: [%s]', table.concat(usados, ' '))
end

-- Pulsa un control PULSO frames, re-afirmando set_value(1) cada frame como
-- hace insertar(). set_value es un OR con la secuencia fisica: no estorba al
-- jugador. En el menu del frontend no corre este Lua: ahi lo hace el panel por
-- teclas.
local function pulsar(control)
	local token = PANEL_CTRL[control]
	if not token then K.log('panel: control desconocido: %s', tostring(control)) return end
	local campo = K.E.campo(token)
	if not campo then K.log('panel: esta maquina no tiene %s (%s)', control, token) return end
	local e = K.estado()
	e.pulsos_panel = e.pulsos_panel or {}
	campo:set_value(1)
	table.insert(e.pulsos_panel, { campo = campo, quedan = K.C.PULSO })
	K.log('panel: pulsar %s (%s) durante %d frames', control, token, K.C.PULSO)
end

-- Cada frame: mantiene pulsados los controles vivos y suelta los vencidos.
local function procesar_pulsos(e)
	local lista = e.pulsos_panel
	if not lista or #lista == 0 then return end
	for i = #lista, 1, -1 do
		local p = lista[i]
		p.quedan = p.quedan - 1
		if p.quedan <= 0 then
			pcall(function() p.campo:set_value(0) end)
			table.remove(lista, i)
		else
			pcall(function() p.campo:set_value(1) end)
		end
	end
end

-- 'insertar N': meter N creditos gratis. Va con set_value, que el detector de
-- monedas NO ve (lee el boton fisico): no son monedas del jugador, se apuntan
-- aparte como evento 'panel'. Si cuentan para el aviso de salida: el jugador
-- no debe irse dejando creditos (decision de Eloy 2026-10-31).
local function insertar(e, n)
	local log, F = K.log, K.F
	e.gracia = nil   -- creditos pedidos por el panel: no son NVRAM, no se barren
	if e.arranque then
		log('panel: "insertar %d" ignorado, la placa aun arranca', n)
	elseif K.C.ROM == 'mwalk' and e.leer_ram and e.escribir_ram then
		-- Moonwalker (Sega System 18) IGNORA set_value en su COIN1 (medido: el
		-- bit del puerto no se mueve). El credito se ESCRIBE en su contador
		-- verificado (ff2000): probado que pega y que START lo consume.
		local ok, v = pcall(e.leer_ram)
		local base = (ok and type(v) == 'number') and v or 0
		local nuevo = math.min(base + n, K.C.TOPE)
		pcall(e.escribir_ram, nuevo)
		F.registrar_moneda('panel', n)
		if e.aviso then e.aviso.entra(n) end
		log('panel: %d credito(s) escritos en ff2000 (mwalk, coin no simulable): %d -> %d', n, base, nuevo)
	else
		e.restantes = (e.restantes or 0) + n
		if e.fase == 'fin' then K.empezar_insercion(e) end
		F.registrar_moneda('panel', n)
		if e.aviso then e.aviso.entra(n) end
		log('panel: inyectar %d credito(s) en la partida', n)
	end
end

-- El paso del frame. Devuelve true si la maquina se cierra ('salir'): entonces
-- no sigue el frame.
function M.paso(e)
	local ordenes = K.F.leer_panel_cmd()
	for _, orden in ipairs(ordenes or {}) do
		if orden == 'salir' then
			K.log('panel: salir del juego')
			K.cerrar_ranura_ya(e)
			manager.machine:exit()
			return true
		end
		local ctrl = orden:match('^pulsar%s+(%S+)$')
		local n = tonumber(orden:match('^insertar%s+(%d+)$') or '')
		if ctrl then
			if e.arranque then
				K.log('panel: "pulsar %s" ignorado, la placa aun arranca', ctrl)
			else
				pulsar(ctrl)
			end
		elseif n and n > 0 and e.campo then
			insertar(e, n)
		else
			K.log('panel: orden ignorada: %s', orden)
		end
	end
	procesar_pulsos(e)
	return false
end

return M
