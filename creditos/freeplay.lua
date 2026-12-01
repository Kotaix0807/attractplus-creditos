-- freeplay.lua - el free play, juego a juego.
--
-- Con la tarifa global en 'freeplay' (la pone el panel web), cada juego se
-- queda gratis por la primera via que funcione en el:
--
--   1. DIP de free play de la placa (lo pone precio.lua): manda el DIP y aqui
--      no se toca nada, o se taparia el rotulo FREE PLAY del propio juego.
--   2. Escritura del contador (ESCRIBIR_FREEPLAY): se re-escribe cuando baja.
--   3. Tap de lectura (FREEPLAY_TAP): el juego LEE siempre creditos, sin que
--      se escriba la RAM (para placas en las que escribir ensucia el video).
--   4. Vida (VIDA_FREEPLAY): juegos sin creditos, la moneda compra vida.
--   5. Por moneda (por defecto, si se conoce el contador): se mete una moneda
--      por la ranura cuando quedan pocos creditos. El juego gestiona su propio
--      contador, asi que no se corrompe nada.
--   FREEPLAY_NADA: juegos sin boton de start, en los que el START mete la moneda.
--
-- Cada entrada de las tablas se midio en la cabina; los comentarios dicen como.
-- Uso: local FP = dofile(dir .. 'freeplay.lua'); FP.iniciar(K) antes de montar.
local M = {}
local K   -- contexto de creditos.lua (ver FP.iniciar)

-- Tras un intento de reponer que la placa IGNORA (p.ej. btime durante la partida
-- no admite subir los creditos por encima de la reserva), frames a esperar antes
-- de reintentar. Sin esto se pulsaba COIN1 cada ~16 frames sin fin. ~3 s: corto
-- para reponer al volver al titulo (fin de partida), largo para no martillar.
local FREEPLAY_REINTENTO = 180

-- Juegos SIN credito: la "moneda" compra VIDA que se agota sola (Gauntlet). No
-- hay contador que mantener; en free play se deja la vida de cada jugador ACTIVO
-- pegada a VIDA_OBJETIVO para que no mueran. Direcciones u16 big-endian (68010),
-- confirmadas en la cabina 2026-11-02 (la vida sube al meter moneda y drena al
-- jugar; paso de 4 bytes por jugador). Solo se escribe entre 1 y VIDA_OBJETIVO-1:
-- asi no se activan slots muertos (vida 0) ni se pisa la comida (vida > objetivo).
local VIDA_FREEPLAY = {
	gauntlet = { 0x9048D8, 0x9048DC, 0x9048E0, 0x9048E4 },  -- Warrior/Valkyrie/Wizard/Elf
	gaunt2   = { 0x904982, 0x904986, 0x90498A, 0x90498E },  -- Red/Blue/Yellow/Green
}
VIDA_FREEPLAY.gauntlet2p = VIDA_FREEPLAY.gauntlet
VIDA_FREEPLAY.gaunt22p   = VIDA_FREEPLAY.gaunt2

-- Free play por ESCRITURA directa, para juegos donde insertar monedas NO mantiene
-- los creditos (btime no las admite con la partida en curso). Cuando el contador
-- baja de 'valor' se re-escribe a 'valor' y se escribe 'disparo' = 'disparo_valor':
-- es un byte que la placa vigila; el credito escrito no surte efecto hasta que ese
-- byte VARIA. Medido por Eloy en btime (001D=FF, 00F9=1). Reemplaza al pulso de
-- moneda en esos juegos.
-- 'tope' = valor al que la placa RECORTA el contador (btime lo capa en 9 aunque
-- le escribamos 0xFF). Solo se repone cuando el contador cae por debajo de 'tope',
-- no cuando es < valor: si no, al estar siempre capado a 9 reescribiriamos cada
-- frame y oscilaria 0xFF<->9 peleando con el juego (como dkong3).
-- 'umbral' (opcional): si se da, solo se repone cuando el contador cae por DEBAJO
-- de 'umbral' (no en cada partida). btime lo usa para no disparar 00F9 en cada
-- START (el disparo reprocesa creditos y retrasaba un pelin el inicio); asi solo
-- repone ~1 de cada 'tope' partidas. Sin 'umbral' se repone en cuanto baja de 'tope'.
local ESCRIBIR_FREEPLAY = {
	btime = { contador = 0x001d, valor = 0xff, tope = 9, umbral = 2, disparo = 0x00f9, disparo_valor = 1 },
	-- commando: contador BCD en e030, SIN disparo (la placa mantiene lo escrito y no
	-- lo recorta). 0x99 = "CREDIT 99" (verificado en pantalla). tope=0x99: repone en
	-- cuanto baja de 99. Verificado por Eloy.
	commando = { contador = 0xe030, valor = 0x99, tope = 0x99 },
	-- defender (Williams): contador BCD en a037, SIN disparo. 0x09 = "9 creditos".
	-- tope=9: repone al bajar de 9. Verificado por Eloy (8 o 9 valen).
	defender = { contador = 0xa037, valor = 0x09, tope = 9 },
	-- digdug: el contador NO esta en maincpu sino en el chip Namco 51xx (data 0x19).
	-- creditos.dat lo apunta ahi y GA_ESTADO.cred_space usa ese espacio. OJO: en
	-- digdug SOLO se puede SUBIR el contador (decrementarlo rompe el juego); como
	-- fp_escribir solo escribe cuando v < tope, nunca baja. Sin disparo. Verificado
	-- por Eloy (le puso 5 con un watchpoint; aqui repone a 9 cuando baja de 9).
	digdug = { contador = 0x19, valor = 9, tope = 9 },
	dkong = { contador = 0x6001, valor = 9, tope = 99 },
	dkongjr = { contador = 0x6001, valor = 9, tope = 99 },
	-- frogger: NO va aqui. Escribir 0x83e1 por frame corrompe el video jugando; va en
	-- FREEPLAY_TAP (tap de lectura, sin escribir la RAM). Ver alli.
	rbtapper = { contador = 0xe011, valor = 9, tope = 99 },
	-- robocop (Data East dec0, 68000): contador BCD en 0xff8dc5 (cheat Infinite
	-- Credits=99). La main RAM se espeja en 0x318dc5 y 0xff8dc5 (mismo byte); el
	-- juego la lee por la vista 0xff8xxx. Escritura post-arranque, sin glitch (dec0
	-- es tile, no como dkong3). Clones robocopu/w/b/j/u0 usan la misma dir.
	robocop = { contador = 0xff8dc5, valor = 0x99, tope = 0x99 },
	-- sf (Street Fighter, Capcom 68000): contador BINARIO en 0xff865d, topa en 9.
	-- El watchpoint de SOLO-escritura no lo congelaba (el juego no reescribe en
	-- atraccion); escritura por frame (post-arranque) si. Verificado: 'CREDIT 9'.
	sf = { contador = 0xff865d, valor = 9, tope = 9 },
	-- sfiii3 (CPS3, SH-2): CPS3 no tiene DIPs (tarifa en menu de servicio/EEPROM);
	-- se da free play escribiendo el contador BINARIO 0x2007CE0 (cheat Infinite
	-- Credits), topa en 9. Verificado en pantalla: 'CREDITS:9 / PRESS START'.
	sfiii3 = { contador = 0x2007ce0, valor = 9, tope = 9 },
	-- simpsons2p (Konami, 6809): CPS no aplica; el juego no ofrece free play en su
	-- menu de servicio (de ahi el parche de ROM de la comunidad), pero el contador
	-- de creditos 0x4838 (verificado por Eloy en creditos.dat) es escribible, asi
	-- que damos free play escribiendolo, sin tocar la ROM. Binario, topa en 9.
	-- Verificado en pantalla: 'CREDIT 9' limpio en el titulo, sin basura.
	simpsons2p = { contador = 0x4838, valor = 9, tope = 9 },
	-- --- Tanda 2026-11-09: juegos sin DIP de free play, contador escrito por frame.
	-- Todos verificados en pantalla ('CREDIT(S) 9' limpio) metiendo el valor y
	-- capturando la ventana. Direcciones de creditos.dat (verificadas por Eloy o
	-- confirmadas aqui por comportamiento). Binario/BCD de un digito -> 9 = 0x09.
	["1943"]   = { contador = 0xe312,     valor = 9, tope = 9 },
	arkanoid   = { contador = 0xc432,     valor = 9, tope = 9 },
	avsp       = { contador = 0xff818c,   valor = 9, tope = 9 },   -- CPS2
	-- berzerk: unidades en el NIBBLE ALTO (0x90 = 9 creditos); el write se mantiene
	-- (creditos.dat lo creia 'solo lectura', pero escrito por frame si surte efecto).
	berzerk    = { contador = 0x08a5,     valor = 0x90, tope = 0x90 },
	bublbobl   = { contador = 0xe366,     valor = 9, tope = 9 },
	-- ddragon (Double Dragon, Technos/Taito, 6809): contador BCD 0x21 (DAA, topa en
	-- 0x99), DEDICADO -- el juego no lo reescribe jugando (verificado 2026-11-15), asi
	-- que mantenerlo por escritura NO corrompe (a diferencia de frogger/dkong3). PERO
	-- escribir el contador no saca del modo atraccion: la placa solo "acepta" creditos
	-- corriendo su rutina de moneda (reinicia la pila y entra al titulo). Probado que
	-- ni escribir 0x21=9 ni ademas fijar el estado post-moneda (0x26=1,0xE71/72=0)
	-- hace que START arranque. Por eso 'pulso_inicial': cuando el contador esta a 0
	-- (atraccion) se mete UNA moneda por la ranura para salir, y luego se mantiene 9
	-- por escritura. Verificado: 1 moneda + escribir 0x21=9 -> START consume (9->8),
	-- 9 creditos jugables con un solo sonido de moneda.
	ddragon    = { contador = 0x21, valor = 9, tope = 9, pulso_inicial = true },
	mario      = { contador = 0x6bf1,     valor = 9, tope = 9 },   -- limpio, no como dkong3
	megaman2   = { contador = 0xff8068,   valor = 9, tope = 9 },   -- CPS2
	mvsc       = { contador = 0xff4499,   valor = 9, tope = 9 },   -- CPS2
	ncv2       = { contador = 0x400da9,   valor = 9, tope = 9 },
	snowbros   = { contador = 0x100195,   valor = 9, tope = 9 },
	ssf2t      = { contador = 0xff82e9,   valor = 9, tope = 9 },   -- CPS2
	tapper     = { contador = 0xe011,     valor = 9, tope = 9 },   -- como rbtapper
	tekken     = { contador = 0x267038,   valor = 9, tope = 9 },   -- System11
	tekken2    = { contador = 0x801c8d80, valor = 9, tope = 9 },   -- System11 (RAM PSX KSEG0)
	tron       = { contador = 0xc501,     valor = 9, tope = 9 },
	["19xxu"]  = { contador = 0xff4d15,   valor = 9, tope = 9 },   -- CPS2
	-- xevious: contador en el chip Namco 51xx (cred_space = :51xx:mcu data 0x19, lo
	-- fija creditos.dat), igual que digdug. Solo SUBE (nunca baja), que es lo que hace
	-- fp_escribir. 'CREDIT 09' verificado en pantalla.
	xevious    = { contador = 0x19,       valor = 9, tope = 9 },
}

-- Juegos SIN boton de start: el programa arranca la partida EL SOLO en cuanto
-- entra una moneda (polepos: medido 2026-11-15, moneda en el frame 1500 ->
-- "PREPARE" y carrera; control sin moneda -> sigue en attract). El mueble
-- original no tiene start (volante, pedales y palanca; el "START 1" del driver
-- es auto_start_r, lo pulsa el programa). Consecuencia: mantenerles un credito
-- en free play (por escritura O por pulso) encadena partidas sin fin, porque al
-- terminar el programa ve credito y arranca otra -- que es lo que veia Eloy.
-- En free play NO se les mantiene nada: el boton de moneda hace de start
-- gratis, una pulsacion = una partida, y al terminar vuelve al attract.
-- (polepos estuvo en ESCRIBIR_FREEPLAY con valor=2: de ahi venia el encadenado.)
-- ssriders: START solo vale en la pantalla que sale justo tras una moneda; con
-- creditos dentro vuelve a la demo y ahi START no hace nada (medido en la cabina
-- 2026-11-18), asi que mantenerle creditos por RAM no sirve. Mismo remedio que
-- polepos: START mete la moneda y la 2a pulsacion empieza. Sus ranuras son
-- independientes: el START de P2 mete en COIN2 (credito de P2 en 0x104046).
-- 'tope2': contador de la otra ranura; su START solo mete moneda con el a 0 (si
-- no, P2 acumulaba creditos sin fin: el cerrojo solo vigila COIN1).
local FREEPLAY_NADA = { polepos = true, ssriders = { START2 = 'COIN2', tope2 = 0x104046 } }
-- El rotulo de free play de estos juegos ensena COMO jugar: sin el, el jugador
-- (y Eloy) ve el attract quieto y cree que el free play no existe.
local ROTULO_GRATIS = FREEPLAY_NADA[emu.romname and emu.romname() or '']
	and 'GRATIS: PULSA START' or 'JUEGO GRATIS'
-- clones (misma direccion que su set base)
for _, c in ipairs({ 'robocopu', 'robocopu0', 'robocopw', 'robocopb', 'robocopj' }) do
	ESCRIBIR_FREEPLAY[c] = ESCRIBIR_FREEPLAY.robocop
end
for _, c in ipairs({ 'commandob', 'commandob2', 'commandob3', 'commandoj', 'commandou', 'commandou2' }) do
	ESCRIBIR_FREEPLAY[c] = ESCRIBIR_FREEPLAY.commando
end
for _, c in ipairs({ 'defenderb', 'defenderg', 'defenderom', 'defenderw' }) do
	ESCRIBIR_FREEPLAY[c] = ESCRIBIR_FREEPLAY.defender
end

-- Free play por TAP de LECTURA: para juegos donde ESCRIBIR el contador por frame
-- pelea con el redibujado del marcador y deja una "barra de basura" (dkong3). En
-- vez de escribir, se intercepta la LECTURA de la direccion y se devuelve 'valor'
-- (equivale al watchpoint de MAME 'wpset dir,1,rw,1,{b@dir=valor;g}'): el juego
-- siempre ve creditos y nunca llega a 0, y como solo se toca en el instante de la
-- lectura NO hay carrera con el dibujo. Dir y metodo de Eloy (dkong3 6bf1).
-- Cada juego es una LISTA de {dir, valor}: algunos tienen VARIAS copias del
-- contador (Williams) y hay que forzar todas.
local FREEPLAY_TAP = {
	-- NI dkong3 NI frogger van aqui (los dos con el tap daban basura grafica):
	--  * dkong3: su 0x6bf1 SE REUSA como variable grafica en el invernadero y el VIDEO
	--    lo lee directo; el tap solo falsea las lecturas de la CPU, el byte guardado
	--    queda mal -> barra de basura (captura real de la cabina 2026-11-15).
	--  * frogger: el tap fuerza el credito a 2 CUANDO el attract ya habia empezado su
	--    demo (a credito 0); el juego corta la demo pero NO borra la ranita, que se
	--    queda pegada sobre "ONE OR TWO PLAYERS" (captura real 2026-11-15). El tap
	--    cambia el valor leido sin que el juego redibuje.
	-- Los dos usan free play por MONEDA: el juego gestiona su propio contador (START y
	-- la rutina de moneda redibujan limpio). Y los dos, tras una partida 2P, solo
	-- bancaban 1 credito en el attract, asi que necesitan tarifa GENEROSA (1 moneda =
	-- muchos creditos): dkong3 por su Coinage (1C/6Cr en COIN1); frogger por la ranura
	-- COIN2 (su Konami da B 1/6) -> ver FREEPLAY_COINAGE y FREEPLAY_MONEDA.
	-- atetris: la tarifa (free play) vive en el menu de servicio -> EEPROM (chip XICOR
	-- X2804, 0x2400-0x25FF), no en un DIP. El juego cachea ese ajuste en RAM: 0x08bc =
	-- 0xE0 es el flag de FREE PLAY (hallado comparando el EEPROM/RAM con free play
	-- off/on). Forzar su lectura a 0xE0 da el rotulo real "FREE PLAY" (verificado por
	-- captura, identico al EEPROM puesto a mano en el menu de servicio).
	atetris = { { dir = 0x08bc, valor = 0xe0 } },
	-- joust (Williams): el contador de creditos (BCD) tiene DOS copias, 0xa0f2 y
	-- 0xa0f4; hay que forzar las dos a 5. Hallado por Eloy con watchpoints rw.
	joust = { { dir = 0xa0f2, valor = 5 }, { dir = 0xa0f4, valor = 5 } },
	-- robotron (Williams, 6809): contador de creditos (BCD) en 0x9851. Mismo enfoque
	-- que joust. El free play "de verdad" vive en el CMOS (0xcc00-0xcfff), pero
	-- forzar el contador da free play funcional sin tener que tocar el CMOS.
	robotron = { { dir = 0x9851, valor = 5 } },
}
-- --- Free play por MONEDA con tarifa GENEROSA (dkong3) ---
-- Algunos juegos no admiten ni escritura ni tap del contador (dkong3 reusa su 0x6bf1
-- como variable grafica en el invernadero y el VIDEO lo lee directo -> barra de
-- basura). Ahi el credito lo tiene que gestionar el propio juego (free play por
-- moneda, que sale limpio). Pero el pulso de moneda solo reponia 1 tras una partida
-- 2P. Solucion: poner la tarifa del juego en MUCHOS creditos por moneda, asi UNA
-- moneda (un pulso, un sonido) da para varias partidas 2P y casi nunca hay que
-- reponer. Va aqui, entre las dos fotos de los DIP, para que el hard_reset de
-- abajo lo aplique en el mismo arranque (antes iba despues y llegaba tarde).
local FREEPLAY_COINAGE = {
	dkong3  = '1 Coin/6 Credits',
	-- frogger: su tarifa Konami da "B 1/6" (COIN2 = 1 moneda/6 creditos); COIN1 (A)
	-- solo llega a 1/1. Con esta opcion + pulsar COIN2 (FREEPLAY_MONEDA), 1 moneda da
	-- 6 creditos -> sobra para 2P tras una partida (antes el pulso de COIN1 dejaba 1).
	frogger = 'A 1/1 B 1/6 C 1/1',
}
-- Ranura de moneda a pulsar en free play, por juego: algunos solo dan muchos
-- creditos por moneda en OTRA ranura (frogger: la generosa es COIN2 = slot B, 1/6).
-- En free play el jugador no mete monedas, asi que pulsar COIN2 no estorba. Se
-- combina con FREEPLAY_COINAGE (que pone esa tarifa). Cambia el campo que pulsa la
-- maquina de insertar(); el resto (contador) lee la RAM, no el conteo de monedas.
local FREEPLAY_MONEDA = { frogger = 'COIN2' }
M.ESCRIBIR = ESCRIBIR_FREEPLAY
M.NADA     = FREEPLAY_NADA
M.ROTULO   = ROTULO_GRATIS

-- K: { C, log, E (entradas.lua), campo (COIN1), empezar_insercion,
--      freeplay (bool), freeplay_dip (bool) }
function M.iniciar(contexto) K = contexto end

-- FREEPLAY_COINAGE: la tarifa generosa. Va entre las dos fotos de los DIP de
-- precio.lua, para que el reinicio de la placa la aplique en este arranque.
function M.coinage(freeplay, log)
	local quiere = FREEPLAY_COINAGE[emu.romname and emu.romname() or '']
	if not (quiere and freeplay) then return end
	for _, port in pairs(manager.machine.ioport.ports) do
		for _, campo in pairs(port.fields) do
			if campo.type_class == 'dipswitch' and campo.settings then
				for valor, texto in pairs(campo.settings) do
					if texto == quiere and campo.user_value ~= valor then
						campo.user_value = valor
						log('free play: tarifa de %s a "%s" (creditos de sobra por moneda)',
							emu.romname(), quiere)
					end
				end
			end
		end
	end
end

-- FREEPLAY_NADA en free play: los START de P1/P2 OPERAN LA MONEDA (pedido por
-- Eloy 2026-11-16). Se anexa a la secuencia del campo con
-- set_default_input_seq, que NO toca el .cfg. Va ANTES de que el detector
-- copie la secuencia de la moneda, para que esas pulsaciones cuenten.
function M.start_moneda()
	local otra = K.freeplay and FREEPLAY_NADA[K.C.ROM]
	if not (otra and K.campo) then return end
	local log, e = K.log, K.estado()
	local okm, err = pcall(function()
		local entrada = manager.machine.input
		local iop = manager.machine.ioport
		otra = (type(otra) == 'table') and otra or {}
		local function anexar(campo, tk)
			local tipo, jug = iop:token_to_input_type(tk)
			local sq = iop:type_seq(tipo, jug, 'standard')
			local t = sq and entrada:seq_to_tokens(sq)
			if t and t ~= '' then
				local base = entrada:seq_to_tokens(campo:input_seq('standard'))
				local con = entrada:seq_from_tokens(base .. ' OR ' .. t)
				local sin = entrada:seq_from_tokens(base)
				campo:set_default_input_seq('standard', con)
				-- Si la placa se reinicia, la secuencia vuelve a la original;
				-- si no, se anexaria dos veces.
				e.deshaceres[#e.deshaceres + 1] = function()
					pcall(function() campo:set_default_input_seq('standard', sin) end)
				end
				return con, sin
			end
		end
		for _, tk in ipairs({ 'START1', 'START2' }) do
			local c = otra[tk] and K.E.campo(otra[tk]) or K.campo
			if c then
				local con, sin = anexar(c, tk)
				-- la otra ranura no tiene cerrojo: su tope se lleva aparte, por frame
				if c ~= K.campo and otra.tope2 and con then
					e.tope2 = { campo = c, con = con, sin = sin, dir = otra.tope2, puesto = true,
						space = manager.machine.devices[':maincpu'].spaces['program'] }
				end
			end
		end
	end)
	if okm then
		e.moneda_gratis = true   -- esas pulsaciones no son dinero: no se apuntan
		log('free play: START de P1/P2 operan la moneda en este juego (solo esta sesion)')
	else
		log('AVISO: no pude mapear los START a la moneda: %s', tostring(err))
	end
end

-- Free play por moneda (via 5), decidido al conocer el contador de la RAM.
-- Credito por RAM solo si NO hay DIP (con DIP, se taparia el FREE PLAY). En
-- las direcciones importadas (cheat) se PRUEBA, con red de seguridad en
-- M.paso_ram: si meter monedas no sube el contador, se desiste.
function M.preparar_ram(comprobada)
	local e, log = K.estado(), K.log
	local nada = FREEPLAY_NADA[K.C.ROM]
	e.freeplay_ram = K.freeplay and not K.freeplay_dip and (e.escribir_ram ~= nil) and not nada
	e.freeplay_n = K.C.FREEPLAY_N
	e.freeplay_prueba = e.freeplay_ram and not comprobada or nil
	if K.freeplay and nada then
		log('free play: este juego arranca solo al entrar la moneda (sin boton '
			.. 'de start); no mantengo credito -- el boton de moneda da partidas gratis')
	elseif e.freeplay_ram and comprobada then
		log('free play: mantendre %d credito(s) en la RAM de este juego', e.freeplay_n)
	elseif e.freeplay_ram then
		log('free play: PROBANDO %d credito(s) en direccion importada (red de seguridad activa)',
			e.freeplay_n)
	elseif K.freeplay and K.freeplay_dip then
		log('free play: por DIP; no escribo la RAM para que se vea FREE PLAY')
	elseif K.freeplay then
		log('free play: sin DIP ni direccion en este juego -- REVISAR')
	end
end

-- Las vias 2, 3 y 4, y la ranura generosa. Despues de montar el contador.
function M.montar()
	if not K.freeplay then return end
	local e, log, rom = K.estado(), K.log, K.C.ROM
	local cpu = function() return manager.machine.devices[':maincpu'].spaces['program'] end

	-- 4. vida (Gauntlet)
	e.vida_peg = VIDA_FREEPLAY[rom]
	if e.vida_peg then
		e.vida_space = cpu()
		log('free play por VIDA: mantengo la vida de los jugadores en %d (%s)',
			K.C.VIDA_OBJETIVO, rom)
	end

	-- 2. escritura directa
	local cfg = ESCRIBIR_FREEPLAY[rom]
	if cfg then
		cfg.space = e.cred_space or cpu()
		e.fp_escribir = cfg
		e.freeplay_ram = false   -- reemplaza al pulso de moneda
		-- Las importadas (cheat) quedan 'a_prueba' a la espera de una moneda, y
		-- eso bloquearia la escritura. Estas ya estan verificadas (Eloy).
		e.a_prueba = nil
		if cfg.disparo then
			log('free play por ESCRITURA: %04x=%d, disparo %04x=%d (%s)',
				cfg.contador, cfg.valor, cfg.disparo, cfg.disparo_valor, rom)
		else
			log('free play por ESCRITURA: %04x=%d, sin disparo (%s)', cfg.contador, cfg.valor, rom)
		end
	end

	-- 3. tap de lectura
	local lista = FREEPLAY_TAP[rom]
	if lista then
		local sp = e.cred_space or cpu()
		e.fp_taps = {}   -- vivos en GA_ESTADO: que el recolector no se los lleve
		for _, t in ipairs(lista) do
			local ok, tap = pcall(function()
				return sp:install_read_tap(t.dir, t.dir, 'fp_tap',
					-- Durante el arranque se devuelve el valor real: asi no se rompe
					-- el test de RAM de la placa (joust escribe patrones aqui y
					-- comprueba que se lean igual).
					function(offset, data, mask)
						if K.estado().arranque then return data end
						return t.valor
					end)
			end)
			if ok then
				e.fp_taps[#e.fp_taps + 1] = tap
				log('free play por TAP de lectura: %04x -> %d (%s)', t.dir, t.valor, rom)
			else
				log('free play TAP fallo %04x (%s): %s', t.dir, rom, tostring(tap))
			end
		end
		if #e.fp_taps > 0 then e.freeplay_ram = false end
	end

	-- la ranura que da muchos creditos por moneda (frogger: COIN2)
	local tk = FREEPLAY_MONEDA[rom]
	if tk then
		local c = K.E.campo(tk)
		if c then
			e.campo = c
			log('free play: pulsare %s (ranura generosa) en %s', tk, rom)
		else
			log('free play: no encuentro la ranura %s en %s, sigo con la de por defecto', tk, rom)
		end
	end
end

-- 4. Vida pegada a VIDA_OBJETIVO. Solo entre 1 y objetivo-1 (no activa slots
-- muertos ni pisa la comida). SOLO tras una moneda del jugador: durante la
-- atraccion el demo usa estos mismos slots, y pegarlos dejaba el demo inmortal
-- sin dejar empezar partida (medido 2026-11-02). u16 big-endian.
function M.paso_vida(e)
	if e.vida_peg and not e.arranque and e.metidos > 0 then
		local sp, objetivo = e.vida_space, K.C.VIDA_OBJETIVO
		for _, a in ipairs(e.vida_peg) do
			local ok, v = pcall(sp.read_u16, sp, a)
			if ok and type(v) == 'number' and v >= 1 and v < objetivo then
				pcall(sp.write_u16, sp, a, objetivo)
			end
		end
	end
end

-- 2. Cuando el contador baja, se re-escribe a 'valor' y se dispara el byte que
-- la placa vigila (si no, el credito escrito no surte efecto).
function M.paso_escritura(e)
	local w = e.fp_escribir
	if not w or e.arranque then return end
	-- pulso_inicial (ddragon): escribir el contador no saca del modo atraccion;
	-- con el contador a 0 se mete UNA moneda por la ranura y no se escribe
	-- todavia. Al subir el contador (ya en el titulo) se mantiene por escritura.
	local listo = true
	local ok, v = pcall(w.space.read_u8, w.space, w.contador)
	if w.pulso_inicial and ok and type(v) == 'number' and v == 0 then
		listo = false
		if e.fase == 'fin' then
			e.restantes = 1
			K.empezar_insercion(e)
		end
	end
	if listo and ok and type(v) == 'number' and v < (w.umbral or w.tope) then
		pcall(w.space.write_u8, w.space, w.contador, w.valor)
		if w.disparo then
			pcall(w.space.write_u8, w.space, w.disparo, w.disparo_valor)
		end
	end
	-- 2o contador independiente (ssriders: P2 tiene su propio credito)
	if listo and w.contador2 then
		local ok2, v2 = pcall(w.space.read_u8, w.space, w.contador2)
		if ok2 and type(v2) == 'number' and v2 < (w.umbral or w.tope) then
			pcall(w.space.write_u8, w.space, w.contador2, w.valor)
		end
	end
end

-- 5. Por moneda: si quedan freeplay_n creditos o menos, se mete una moneda por
-- la ranura. Escribir el contador cada frame peleaba con el juego y corrompia el
-- video (dkong3); la moneda pasa por el codigo del propio juego.
function M.paso_ram(e)
	if not e.freeplay_ram or e.arranque then return end
	local okf, v = pcall(e.leer_ram)
	if not (okf and type(v) == 'number' and e.fase == 'fin') then return end

	-- Resultado del intento ANTERIOR: si la moneda no subio el contador, la
	-- placa la ignora ahora (partida en curso) y se espera antes de reintentar.
	if e.freeplay_intento then
		if v > e.freeplay_intento then
			e.freeplay_cooldown = 0
			if e.freeplay_prueba then
				e.freeplay_prueba = nil
				K.log('free play por moneda OK en %s', K.C.ROM)
			end
		else
			e.freeplay_cooldown = FREEPLAY_REINTENTO
			-- Red de seguridad (importadas): la direccion de lectura no sirve.
			if e.freeplay_prueba then
				e.freeplay_fallos = (e.freeplay_fallos or 0) + 1
				if e.freeplay_fallos >= 10 then
					e.freeplay_ram = false
					K.log('free play: meter monedas no sube el contador en %s, lo dejo', K.C.ROM)
				end
			end
		end
		e.freeplay_intento = nil
	end

	if (e.freeplay_cooldown or 0) > 0 then
		e.freeplay_cooldown = e.freeplay_cooldown - 1
	-- Regla de Eloy (2026-11-16): se recarga con el contador en freeplay_n o
	-- menos, con UNA pulsacion (la tarifa generosa repone de sobra).
	elseif e.freeplay_ram and v <= (e.freeplay_n or 1) then
		e.restantes = 1
		K.empezar_insercion(e)
		e.freeplay_intento = v   -- para medir el resultado
	end
end

return M
