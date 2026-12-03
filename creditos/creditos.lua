-- creditos.lua - lo que corre DENTRO de MAME en cada partida de la cabina.
--
-- La cabina va con MONEDAS DE VERDAD: la moneda entra sola en el emulador, como
-- en una placa real. Este script la acompana:
--   1. tapa el arranque: pantalla en negro y emulador acelerado mientras la
--      placa hace su test, con la ranura cerrada        (arranque.lua)
--   2. deja la tarifa que toca (1 moneda/1 credito, la del panel o free play)
--      y quita los creditos que la NVRAM traiga de la sesion anterior
--                                                       (precio.lua, freeplay.lua)
--   3. cuenta las monedas y los creditos (exacto en los juegos de creditos.dat)
--      y se lo dice al demonio del Arduino: rele del monedero, display y LEDs
--                                                       (ficheros.lua)
--   4. si el jugador va a salir dejando creditos dentro, frena la salida y le
--      avisa con un cuadro                              (aviso.lua, pantalla.lua)
--   5. atiende las ordenes del panel web                (panel.lua)
--
-- Lo lanza el emulador de Attract-Mode Plus (config/cabina/groovymame.cfg):
--   mame pacman -autoboot_script creditos.lua -autoboot_delay 0
-- El retardo es 0 a proposito: con retardo, las monedas metidas en esos
-- segundos entraban gratis y sin contar (ver CLAUDE.md, «El arranque tapado»).
--
-- Los modulos (todos en este directorio, cargados con dofile):
--   config.lua     las variables GA_* y los ajustes de arranque.dat
--   entradas.lua   buscar y leer botones; el pulsador con antirrebote
--   ficheros.lua   los ficheros de ~/.attract (demonio y panel)
--   precio.lua     la tarifa de este arranque (usa tarifa.lua para los DIP)
--   freeplay.lua   el free play, juego a juego
--   arranque.lua   el arranque tapado y la NVRAM
--   memoria.lua    el contador de creditos de la RAM (creditos.dat)
--   cerrojo.lua    el boton de moneda cerrado cuando la moneda se perderia
--   aviso.lua      el cuadro al salir con creditos dentro
--   panel.lua      las ordenes del panel web y el joystick virtual
--   grabar.lua     grabar video (solo con GA_GRABAR / GA_GRABAR_TECLA)
--   pantalla.lua   lo que se pinta encima del juego
--   ajustes.lua    el lector de arranque.dat
--
-- Este fichero solo los monta y los llama en orden cada frame (por_frame, al
-- final de la seccion «El bucle de cada frame»). El estado vive en la global
-- GA_ESTADO (seccion «Estado»).
--
-- El monedero compartido con el frontend (GA_MONEDERO=1) se quito de aqui el
-- 2026-11-30. Esta entero en las ramas monedero-frontend y
-- creditos-monedero-frontend.

local VERBOSO = os.getenv('GA_VERBOSO') == '1'

-- Un mensaje mal formateado NO debe tumbar a quien lo escribe: este log se
-- llama desde el callback de frame.
local function log(fmt, ...)
	if VERBOSO then
		local ok, txt = pcall(string.format, '[creditos] ' .. fmt, ...)
		print(ok and txt or ('[creditos] ' .. fmt .. '  <no pude formatearlo: '
			.. tostring(txt) .. '>'))
	end
end

-- --- si la placa se reinicio, MAME vuelve a lanzar este script ---
--
-- Comprobado con elevator: la placa se reinicia durante el arranque y MAME
-- relanza el autoboot. Las globales de Lua SOBREVIVEN, asi que aqui todavia
-- esta el estado de la ejecucion anterior. Hay que deshacer lo suyo ANTES de
-- tomar nota de como esta todo: si no, esta ejecucion guardaria como "original"
-- lo que dejo la anterior (el freno quitado, la moneda bloqueada) y al
-- terminar restauraria eso, para siempre.
if GA_ESTADO and GA_ESTADO.deshaceres then
	log('la placa se reinicio: deshago lo de la ejecucion anterior')
	for i = #GA_ESTADO.deshaceres, 1, -1 do
		local ok, err = pcall(GA_ESTADO.deshaceres[i])
		if not ok then log('  no pude deshacer algo: %s', tostring(err)) end
	end
	GA_ESTADO.deshaceres = {}
end

-- ---------------------------------------------------------------
-- Modulos de al lado. La ruta sale del propio script (debug.getinfo funciona
-- en el contexto de -autoboot_script).
-- ---------------------------------------------------------------
local MI_DIR = (debug.getinfo(1, 'S').source or ''):match('^@(.*[/\\])') or ''

local function vecino(nombre)
	local ok, mod = pcall(dofile, MI_DIR .. nombre)
	if ok and (type(mod) == 'table' or type(mod) == 'function') then return mod end
	log('no puedo cargar %s (%s)', nombre, tostring(mod))
	return nil
end

-- Opcionales: sin ellos se pierde esa funcion, pero lo demas sigue.
local AJU = vecino('ajustes.lua')
local T   = vecino('tarifa.lua')
local MEM = vecino('memoria.lua')
local CER = vecino('cerrojo.lua')
local AV  = vecino('aviso.lua')
-- Imprescindibles: sin cualquiera de estos el script no hace nada y MAME corre
-- como si no estuviera, que es lo seguro.
local CONFIG, E, FICH = vecino('config.lua'), vecino('entradas.lua'), vecino('ficheros.lua')
local PRE, FP, ARR = vecino('precio.lua'), vecino('freeplay.lua'), vecino('arranque.lua')
local PAN, GRA, PANT = vecino('panel.lua'), vecino('grabar.lua'), vecino('pantalla.lua')
if not (CONFIG and E and FICH and PRE and FP and ARR and PAN and GRA and PANT) then
	print('[creditos] falta un modulo: no hago nada (ver los mensajes de arriba con GA_VERBOSO=1)')
	return
end

local C = CONFIG(MI_DIR, log, AJU)
local F = FICH(C)

-- ---------------------------------------------------------------
-- La entrada de moneda de esta maquina
-- ---------------------------------------------------------------
local CAMPO, PUERTO = E.campo(C.TOKEN)
if not CAMPO then
	-- No es un error: consolas y ordenadores no tienen ranura de monedas.
	log('esta maquina no tiene entrada "%s", no hay nada que hacer', C.TOKEN)
	return
end
log('encontrado %s en el puerto %s', C.TOKEN, PUERTO)

-- ---------------------------------------------------------------
-- La tarifa. LA PLACA LA LEE AL ARRANCAR EN FRIO: si precio.lua ha cambiado
-- un DIP, se reinicia la maquina (hard_reset; un soft_reset no basta, mwalk no
-- relee). MAME guarda el .cfg, monta la maquina otra vez y relanza este
-- script, que ya encuentra los DIP bien. Se hace aqui y no en precio.lua
-- porque las globales de este script (GA_*) no son las de los modulos.
-- ---------------------------------------------------------------
local TARIFA = PRE.preparar(C, T, FP, log)
if TARIFA.dip_cambiado and not GA_RESET_TARIFA and os.getenv('GA_RESET_TARIFA') ~= '0' then
	GA_RESET_TARIFA = true   -- una sola vez por proceso: sobrevive al reinicio
	GA_ESTADO = nil          -- es de la maquina que se destruye: nada que deshacer
	-- La maquina vieja guarda su NVRAM al destruirse: con nvram=0 hay que
	-- apagarlo ya (medido: mwalk dejaba su nvram escrita, y con ella creditos).
	if not C.GUARDAR_NVRAM then
		pcall(function() manager.machine.options.entries['nvram_save']:value(false) end)
	end
	log('la tarifa cambio un DIP: reinicio la maquina para que la placa lo lea ya')
	manager.machine:hard_reset()
	return
end
local FREEPLAY = TARIFA.freeplay
local CREDITOS_POR = TARIFA.creditos_por

-- Cuantos creditos puede meter UNA moneda. La maquina esta llena cuando la
-- PROXIMA moneda ya no cabe entera (limite 9, 1 moneda = 2 creditos y 8
-- dentro: la moneda daria 10 y se perderia uno). Sale de la tarifa y se
-- corrige con lo que se OBSERVA (e.cpm_visto): un bonus (Missile regala uno
-- cada 4 monedas) sube la cifra.
local CPM_TARIFA = math.max(1, math.ceil(CREDITOS_POR / math.max(1, TARIFA.monedas_por)))
local function maquina_llena(e)
	if not e.tope or not e.memoria or e.a_prueba then return false end
	local n = e.memoria.dentro()
	if type(n) ~= 'number' then return false end
	return (n + math.max(CPM_TARIFA, e.cpm_visto or 0)) > e.tope
end

-- ---------------------------------------------------------------
-- Estado, global a proposito: si fuera local del chunk, el recolector de
-- basura podria llevarse la suscripcion al notificador y los callbacks
-- dejarian de dispararse.
-- ---------------------------------------------------------------
GA_ESTADO = {
	campo     = CAMPO,   -- la moneda que pulsa insertar() (frogger: COIN2)
	restantes = 0,       -- monedas que insertar() tiene por meter
	reloj     = 0,
	fase      = 'fin',   -- insertar(): 'pulso' | 'hueco' | 'fin'
	sub       = nil,     -- la suscripcion al notificador de frame
	deshaceres = {},     -- para dejarlo todo como estaba si la placa se reinicia
	pintor    = nil,     -- lo que se dibuja encima del juego cada frame

	-- arranque (arranque.lua)
	arranque  = false,   -- true mientras la placa arranca
	arranque_frames = 0,
	estable   = 0,       -- frames que el contador lleva quieto
	ultimo_ram = nil,
	turbo     = nil,     -- velocidad y sonido guardados para restaurarlos
	barrido_pronto = false,   -- ya se adelanto la limpieza (barrido=N)?

	-- el contador de la RAM (memoria.lua)
	memoria   = nil,     -- el contador, si se conoce la direccion
	a_prueba  = nil,     -- direccion importada pendiente de comprobar
	leer_ram  = nil, escribir_ram = nil,
	cred_space = nil,    -- espacio del contador (no siempre :maincpu)
	consumido_visto = 0,
	limpiar   = nil,     -- barrido: quita los creditos que nadie pago
	gracia    = nil,     -- frames en que se sigue barriendo tras el arranque
	gracia_veces0 = nil, gracia_barridas = nil,

	-- monedas del jugador
	pulso_moneda = nil,  -- detector del boton fisico (entradas.pulsador)
	cerrojo   = nil,     -- el boton cerrado si la moneda se perderia
	metidos   = 0,       -- creditos que el jugador ha pagado en esta partida
	pendiente = nil,     -- moneda metida a la espera de aparecer en el contador
	tope      = (C.LIMITE > 0) and C.LIMITE or nil,   -- creditos que admite la placa
	tope_medido = false, -- se aprendio ejecutando, no venia de arranque.dat
	cpm_prev  = nil, cpm_visto = nil,   -- creditos por moneda medidos
	switch_ultimo = nil, -- ultimo '0'/'1' escrito para el rele del monedero
	saliendo  = nil,     -- frames de ranura cerrada tras pedir salir (cerrar_ranura_ya)
	creditos_juego_ultimo = nil,        -- ultimo numero escrito para el display

	-- el aviso de salida (aviso.lua)
	aviso     = nil,
	aviso_led_ultimo = nil,
	leer_salir = nil, leer_start1 = nil, leer_start2 = nil,   -- se pueden
	pulso_start1 = nil, pulso_start2 = nil,                   -- sustituir en
	leer_start_fisico = nil, leer_dirs = nil,                 -- las pruebas
	bloquear_start = nil, soltar_start = nil,
	bloqueo_start = 0,   -- cuenta atras del START cerrado tras el aviso

	-- panel y free play (panel.lua, freeplay.lua)
	pulsos_panel = nil,
	freeplay_ram = nil, freeplay_n = nil,
	freeplay_intento = nil, freeplay_cooldown = nil,
	freeplay_prueba = nil, freeplay_fallos = nil,
	fp_escribir = nil, fp_taps = nil,
	vida_peg  = nil, vida_space = nil,
	tope2     = nil,     -- tope de la otra ranura en START-moneda (ssriders P2)
	moneda_gratis = nil, -- los START operan la moneda: no son ingresos
}

-- --- insertar monedas nosotros (panel y free play) ---
-- Pulsa la moneda e.restantes veces: PULSO frames pulsada, HUECO suelta.
-- set_value es un OR con la secuencia fisica, asi que no estorba al jugador,
-- y el detector de monedas (que lee el boton fisico) no la ve.
local function empezar_insercion(e)
	e.fase, e.reloj = 'pulso', 0
end

local function insertar(e)
	e.reloj = e.reloj + 1
	if e.fase == 'pulso' then
		e.campo:set_value(1)
		if e.reloj >= C.PULSO then
			e.campo:set_value(0)
			e.restantes = e.restantes - 1
			e.fase, e.reloj = 'hueco', 0
			log('moneda insertada, quedan %d', e.restantes)
		end
	elseif e.fase == 'hueco' then
		e.campo:set_value(0)
		if e.reloj >= C.HUECO then
			if e.restantes > 0 then
				e.fase, e.reloj = 'pulso', 0
			else
				e.fase = 'fin'
				e.campo:set_value(0)   -- garantiza soltar la moneda
				log('insercion terminada')
			end
		end
	end
end

-- Se va a salir de MAME: la ranura se cierra YA, en este mismo frame. Si se
-- esperara a que el demonio vea desaparecer el proceso, la ranura seguiria
-- aceptando monedas ~1 s despues de salir (medido en la cabina). MAME no da un
-- ultimo frame al salir, asi que el fichero se escribe aqui, no en el paso.
local function cerrar_ranura_ya(e)
	if not C.SWITCH then return end
	if (e.saliendo or 0) <= 0 then   -- con la tecla mantenida, una sola escritura
		F.switch('0')
		log('se sale del juego: monedero switch -> 0 ya')
	end
	e.switch_ultimo, e.saliendo = '0', 60
end

-- Lo que comparten los modulos. OJO: los modulos NO ven las globales de este
-- script (MAME le da su propio entorno y dofile carga en otro), asi que el
-- estado les llega por K.estado(), que devuelve el GA_ESTADO vigente.
local K = {
	estado = function() return GA_ESTADO end,
	C = C, log = log, F = F, E = E, G = GRA,
	campo = CAMPO,
	empezar_insercion = empezar_insercion, cerrar_ranura_ya = cerrar_ranura_ya,
	freeplay = FREEPLAY, freeplay_dip = TARIFA.freeplay_dip,
	rotulo_gratis = FP.ROTULO,
}
FP.iniciar(K)
PAN.iniciar(K)
ARR.iniciar(K)
GRA.iniciar(K)
PANT.iniciar(K)

-- ---------------------------------------------------------------
-- El bucle de cada frame, partido en pasos. por_frame() los llama EN ORDEN,
-- y el orden importa: el cerrojo se ajusta despues de contar la moneda, y la
-- gracia del barrido va despues del gancho de la moneda.
-- ---------------------------------------------------------------
local paso = {}

-- Comprobar que la moneda llego de verdad al contador. Si no llego y el
-- contador ni se movio, la placa esta llena: se apunta como tope para cerrar
-- el boton y no perder las siguientes. Equivocarse sale barato: en cuanto el
-- jugador gaste un credito el contador baja y el boton se abre solo.
function paso.comprobar_moneda(e)
	local p = e.pendiente
	if not p then return end
	local okv, v = pcall(e.leer_ram)
	if not (okv and (type(v) == 'number')) then
		e.pendiente = nil   -- sin poder leer no se descuenta nada
		return
	end
	if v > p.visto then p.visto = v end   -- el maximo: un START baja el contador

	if (p.visto - p.antes) >= p.creditos then
		e.pendiente = nil   -- llegaron todos
		return
	end
	p.plazo = p.plazo - 1
	if p.plazo > 0 then return end

	local llegados = math.max(0, p.visto - p.antes)
	local perdidos = p.creditos - llegados
	if (llegados == 0) and (p.antes > 0) and ((not e.tope) or (p.antes < e.tope)) then
		e.tope, e.tope_medido = p.antes, true
		log('tope aprendido: la placa no admite mas de %d creditos '
			.. '(pon "limite=%d" en arranque.dat y no se pierde ni esa)', p.antes, p.antes)
	end
	if perdidos > 0 then
		if e.aviso then e.aviso.consume(perdidos) end
		e.metidos = math.max(0, e.metidos - perdidos)
		log('la maquina no recogio %d credito(s): no los cuento', perdidos)
	end
	e.pendiente = nil
end

-- La moneda del jugador. El detector lee la secuencia ORIGINAL del boton, asi
-- que salta tambien con el cerrojo echado: es la forma de saber que se pulso.
function paso.moneda_del_jugador(e)
	if not (e.pulso_moneda and e.pulso_moneda.frame()) then return end

	if e.cerrojo and not e.cerrojo.moneda() then
		-- Sin cartel en pantalla (pedido por Eloy 2026-11-22): con la placa
		-- arrancando o llena, el rele apaga el monedero y la moneda se devuelve.
		local motivo = e.cerrojo.motivo()
		if motivo == 'arrancando' then
			log('moneda rechazada: la placa todavia esta arrancando y la tiraria')
		elseif motivo == 'lleno' then
			log('moneda rechazada: la maquina ya tiene sus %d creditos y la tiraria', e.tope or 0)
		else
			log('moneda rechazada: el boton de moneda estaba cerrado')
		end
		return
	end

	if e.filtrar then   -- el boton fisico no llega al juego: se le entrega la moneda
		e.restantes = (e.restantes or 0) + 1
		if e.fase == 'fin' then empezar_insercion(e) end
	end

	if e.aviso then e.aviso.entra(CREDITOS_POR) end
	e.metidos = e.metidos + CREDITOS_POR
	-- Un ingreso: se apunta 1 MONEDA (los ingresos del panel son monedas x
	-- valor). En START-moneda (free play) esas pulsaciones no son dinero.
	if not e.moneda_gratis then F.registrar_moneda('moneda', 1) end

	-- Direccion importada sin comprobar: esta moneda la prueba (paso.cuenta
	-- mira si el byte subio pasado CONFIRMAR).
	if e.a_prueba and not e.a_prueba.reloj and e.leer_ram then
		local okp, v = pcall(e.leer_ram)
		if okp and (type(v) == 'number') then
			e.a_prueba.antes, e.a_prueba.reloj = v, C.CONFIRMAR
		end
	end

	-- Se apunta para comprobar que el juego la recoge. Nunca con una direccion
	-- a prueba: si es falsa el byte no se mueve y se aprenderia un tope falso.
	if (C.COMPROBAR > 0) and e.leer_ram and e.memoria and e.memoria.asentado
			and not e.a_prueba then
		local okp, v = pcall(e.leer_ram)
		if okp and (type(v) == 'number') then
			if e.pendiente then
				e.pendiente.creditos = e.pendiente.creditos + CREDITOS_POR
				e.pendiente.plazo = C.COMPROBAR
			else
				e.pendiente = { antes = v, visto = v, creditos = CREDITOS_POR, plazo = C.COMPROBAR }
			end
		end
	end

	log('moneda del jugador: entra en la maquina')
end

-- Tope de la otra ranura en START-moneda (ssriders P2): su START solo mete
-- moneda mientras su contador este a 0.
function paso.tope_otra_ranura(e)
	local t2 = e.tope2
	if not t2 then return end
	local ok, v = pcall(t2.space.read_u8, t2.space, t2.dir)
	local quiere = ok and (v == 0)
	if ok and (quiere ~= t2.puesto) then
		t2.campo:set_default_input_seq('standard', quiere and t2.con or t2.sin)
		t2.puesto = quiere
	end
end

-- La gracia del barrido. Defender copia los creditos de su CMOS a la RAM un
-- pelin DESPUES de que demos el arranque por terminado (medido: fin en el
-- frame 720 con a037=0, y el 8 de la NVRAM aparece en el 721-750). Mientras
-- el jugador no haya metido NADA, un credito que aparezca en esta ventana solo
-- puede venir de la NVRAM: se barre. Va DESPUES del gancho de la moneda: si
-- una placa acreditara en el mismo frame, metidos ya esta contado.
function paso.gracia_barrido(e)
	if e.arranque or not e.gracia then return end
	-- Desarma con cualquier credito legitimo: moneda contada, inserciones en
	-- cola (panel, free play) o una pulsacion fisica aunque se rechazara.
	if (e.metidos or 0) > 0 or (e.restantes or 0) > 0
		or ((e.pulso_moneda and e.pulso_moneda.veces or 0) > (e.gracia_veces0 or 0)) then
		e.gracia = nil
		return
	end
	e.gracia = (e.gracia > 1) and (e.gracia - 1) or nil
	if not (e.limpiar and e.leer_ram) then return end
	local okg, vg = pcall(e.leer_ram)
	if okg and (type(vg) == 'number') and (vg > 0) then
		e.gracia_barridas = (e.gracia_barridas or 0) + 1
		if e.gracia_barridas > 8 then
			-- La placa repone mas rapido de lo que barremos: rendirse y decirlo.
			log('AVISO: la placa repone sus creditos tras %d barridos; desisto', 8)
			e.gracia = nil
		else
			e.limpiar(vg)
		end
	end
end

-- Cuantos creditos da una moneda DE VERDAD en esta placa (subida de 1..4 en
-- un frame; los saltos grandes son reinicios o free play). Para maquina_llena.
function paso.creditos_por_moneda(e)
	if e.arranque or FREEPLAY or not (e.memoria and e.leer_ram) then return end
	local okc, vc = pcall(e.leer_ram)
	if not (okc and (type(vc) == 'number')) then return end
	local d = e.cpm_prev and (vc - e.cpm_prev) or 0
	if (d >= 1) and (d <= 4) and (d > math.max(CPM_TARIFA, e.cpm_visto or 0)) then
		e.cpm_visto = d
		log('una moneda da %d creditos en este juego: cierro el monedero %d antes del limite',
			d, d - 1)
	end
	e.cpm_prev = vc
end

-- El rele del monedero (demonio moneyBank.py): '1' acepta monedas, '0' las
-- devuelve. '0' mientras arranca, en free play (la moneda se comeria sin dar
-- credito) y con la maquina llena (cerrar solo el boton en MAME no basta: la
-- moneda ya habria caido en la caja). El '0' de salir de MAME lo pone el
-- demonio: al salir no hay ultimo frame (comprobado).
function paso.switch_monedero(e)
	if not C.SWITCH then return end
	if (e.saliendo or 0) > 0 then
		-- Se pidio salir (cerrar_ranura_ya): ranura cerrada. Si MAME no llega a
		-- salir (ESC solo cerraba un menu de MAME), a los 60 frames se reabre.
		e.saliendo = e.saliendo - 1
		return
	end
	local llena = (not e.arranque) and (not FREEPLAY) and maquina_llena(e)
	local v = (e.arranque or FREEPLAY or llena) and '0' or '1'
	if v ~= e.switch_ultimo then
		F.switch(v)
		e.switch_ultimo = v
		log('monedero switch -> %s (%s)', v, e.arranque and 'arrancando'
			or (llena and 'maquina llena, devuelve monedas') or 'juego en marcha')
	end
end

-- Creditos dentro de la maquina, para el panel web. 0 mientras
-- arranca. Sin aviso (GA_AVISO=0) solo queda la lectura exacta de la RAM.
function paso.creditos_dentro(e)
	if not C.CREDITOS_JUEGO then return end
	local n = 0
	if not e.arranque then
		if e.aviso then
			n = e.aviso.dentro() or 0
		elseif e.memoria and not e.a_prueba then
			n = e.memoria.dentro() or 0
		end
	end
	if n ~= e.creditos_juego_ultimo then
		F.creditos_juego(n)
		e.creditos_juego_ultimo = n
		log('creditos dentro -> %d', n)
	end
end

-- Lo que el juego se lleva: exacto si se conoce el contador, estimado por los
-- START si no. De paso, el free play que necesita el contador.
function paso.cuenta(e, s1, s2)
	if e.a_prueba then
		-- Direccion importada a prueba: pasado CONFIRMAR desde la moneda del
		-- jugador, se mira si el byte subio.
		local pr = e.a_prueba
		if not pr.reloj then return end
		pr.reloj = pr.reloj - 1
		if pr.reloj > 0 then return end
		local ok, ahora = pcall(e.leer_ram)
		if ok and pr.antes and (ahora > pr.antes) then
			log('la direccion importada %04x subio de %d a %d con las monedas: '
				.. 'me fio, a partir de ahora la leo', pr.dir, pr.antes, ahora)
			e.memoria.anterior = ahora        -- desde aqui se cuenta
		else
			log('la direccion importada %04x no se movio con las monedas '
				.. '(%s -> %s): la descarto y estimo por los START',
				pr.dir, tostring(pr.antes), tostring(ok and ahora or '?'))
			e.memoria = nil
		end
		e.a_prueba = nil

	elseif e.memoria then
		e.memoria.frame()
		FP.paso_escritura(e)
		FP.paso_ram(e)
		if e.memoria.consumido > e.consumido_visto then
			local n = e.memoria.consumido - e.consumido_visto
			e.consumido_visto = e.memoria.consumido
			F.registrar_moneda('consumido', n)   -- partidas jugadas (exacto)
		end

	elseif s1 or s2 then
		-- Cada START gasta un credito, y el de dos jugadores dos.
		local n = (s1 and 1 or 0) + (s2 and 2 or 0)
		F.registrar_moneda('consumido', n)   -- partidas jugadas (estimado)
		if e.aviso then e.aviso.consume(n) end
	end
end

function paso.aviso(e, s1, s2)
	local salir = e.leer_salir()
	if not e.aviso then
		-- Sin aviso, la tecla de salir saca de MAME en este mismo frame.
		if salir then cerrar_ranura_ya(e) end
		return
	end
	-- "Seguir jugando" es darle a START. Se lee el START FISICO: con el START
	-- bloqueado, type_pressed (s1/s2) devuelve false y no lo veriamos.
	local seguir = (e.leer_start_fisico and e.leer_start_fisico()) or s1 or s2
	local dirs = e.leer_dirs and e.leer_dirs() or nil
	local accion = e.aviso.frame(salir, seguir, dirs)

	-- La tecla de salir que el aviso NO frena saca de MAME en este frame (y la
	-- confirmacion tambien): la ranura se cierra ya.
	if accion == 'salir' or (salir and accion ~= 'bloquear') then cerrar_ranura_ya(e) end

	-- LEDs: apagados con el cuadro puesto, el de salir parpadea cuando solo
	-- falta pulsarlo. ANTES de la accion: tras machine:exit() no se vuelve.
	local le = e.aviso.led_estado()
	if le ~= e.aviso_led_ultimo then
		F.aviso_led(le)
		e.aviso_led_ultimo = le
	end

	if accion == 'bloquear' then
		-- Frena la salida sin tocar ningun mapeo: reset() deja los eventos de
		-- UI en SEQ_PRESSED_RESET, y check_ui_inputs(), que corre despues que
		-- nosotros (ui.cpp:970), ya no los pone a true mientras la tecla siga
		-- pulsada (uiinput.cpp:95).
		manager.machine.uiinput:reset()
	elseif accion == 'salir' then
		manager.machine:exit()
	end

	-- El START cerrado con el aviso puesto y BLOQUEO_START frames despues,
	-- para que el START que cierra el aviso no le de tambien al juego.
	if e.bloquear_start then
		if e.aviso.visible() then
			e.bloqueo_start = C.BLOQUEO_START
			e.bloquear_start()
		elseif (e.bloqueo_start or 0) > 0 then
			e.bloqueo_start = e.bloqueo_start - 1
			if e.bloqueo_start <= 0 then e.soltar_start() end
		end
	end
end

local function por_frame()
	local e = GA_ESTADO

	GRA.paso()
	if C.PANEL_CMD and PAN.paso(e) then return end   -- 'salir': no sigue el frame
	FP.paso_vida(e)
	ARR.paso(e)
	paso.comprobar_moneda(e)
	if e.fase ~= 'fin' then insertar(e) end
	paso.moneda_del_jugador(e)
	if e.cerrojo then e.cerrojo.frame() end   -- despues de contar la moneda
	paso.tope_otra_ranura(e)
	paso.gracia_barrido(e)
	paso.creditos_por_moneda(e)
	paso.switch_monedero(e)
	paso.creditos_dentro(e)

	local s1 = e.pulso_start1 and e.pulso_start1.frame() or false
	local s2 = e.pulso_start2 and e.pulso_start2.frame() or false
	paso.cuenta(e, s1, s2)
	paso.aviso(e, s1, s2)
end

-- ---------------------------------------------------------------
-- El montaje: corre una vez al arrancar y prepara lo que usan los pasos.
-- ---------------------------------------------------------------
local e = GA_ESTADO

-- START-moneda en free play: ANTES de que el detector copie la secuencia.
FP.start_moneda()

-- --- el detector de la moneda y el cerrojo ---
if C.VIGILAR then
	-- Copia explicita de la secuencia: input:seq_pressed() con ella lee el
	-- boton FISICO, aparte de nuestros set_value (set_value es un OR con la
	-- secuencia fisica, ioport.cpp, asi que el campo no los distingue). Y si
	-- fuera una referencia, se vaciaria justo al echar el cerrojo.
	local ok, seq = pcall(function() return emu.input_seq(CAMPO:input_seq('standard')) end)
	if not ok or not seq then
		log('no puedo leer la secuencia del boton (%s), no cuento las monedas', tostring(seq))
	else
		local entrada = manager.machine.input
		e.pulso_moneda = E.pulsador(function() return entrada:seq_pressed(seq) end, C.REBOTE)

		-- Se monta con la secuencia POR DEFECTO, que es la que
		-- set_default_input_seq cambia sin dejar rastro en el .cfg.
		local okd, orig = pcall(function() return emu.input_seq(CAMPO:default_input_seq('standard')) end)
		if C.CERROJO and CER and okd and orig then
			local vacia = emu.input_seq()
			local avisado = false
			-- Deja el campo sin el boton fisico. Comprueba que surtio efecto: si el
			-- juego (o su .cfg) trae una secuencia propia, defseq no manda
			-- (ioport.cpp, seq()). Devuelve ok y los codigos que quedan.
			local function desconectar()
				CAMPO:set_default_input_seq('standard', vacia)
				local okc, ef = pcall(function() return CAMPO:input_seq('standard').length end)
				return okc and (ef == 0), ef
			end
			e.cerrojo = CER.nuevo{
				lleno = function()
					local g = GA_ESTADO
					-- START-moneda (FREEPLAY_NADA): solo se admite con el contador a
					-- 0; si no, aporrear START acumula creditos (Eloy 2026-11-16).
					if g.moneda_gratis and g.leer_ram then
						local okv, v = pcall(g.leer_ram)
						if okv and (type(v) == 'number') and (v >= 1) then return true end
					end
					return maquina_llena(g)
				end,
				bloquear = function()
					if GA_ESTADO.filtrar then return end   -- ya esta desconectado
					local bien, ef = desconectar()
					if not bien and not avisado then
						avisado = true
						log('AVISO: el cerrojo no ha surtido efecto (la secuencia sigue con %s '
							.. 'codigos). El boton de moneda no queda bloqueado.', tostring(ef))
					end
				end,
				soltar = function()
					if not GA_ESTADO.filtrar then CAMPO:set_default_input_seq('standard', orig) end
				end,
				log = log,
			}
			-- Copia local: cuando se ejecute, GA_ESTADO ya sera el siguiente.
			e.deshaceres[#e.deshaceres + 1] = function() CAMPO:set_default_input_seq('standard', orig) end
			log('cerrojo puesto: el boton se cierra mientras arranca y con la maquina llena')
			-- Moneda filtrada (2026-12-02): el contacto del monedero (HS-632 en
			-- SLOW) parpadea a mitad del pulso, y el juego contaba cada parpadeo
			-- como una moneda (dkong: 5 monedas, 9 creditos). El juego deja de leer
			-- el boton fisico y recibe un pulso limpio por cada moneda que el
			-- detector, con su antirrebote, da por buena (moneda_del_jugador).
			if C.FILTRO then
				if desconectar() then
					e.filtrar = true
					log('moneda filtrada: el juego recibe un pulso limpio por moneda')
				else
					CAMPO:set_default_input_seq('standard', orig)
					log('AVISO: no puedo desconectar el boton de moneda: llega al juego sin filtrar')
				end
			end
		elseif C.CERROJO and CER then
			log('no puedo leer la secuencia por defecto de la moneda (%s): sin cerrojo', tostring(orig))
		end
	end
end

-- --- salir, start y las flechas del aviso ---
e.leer_salir  = E.lector('UI_CANCEL', log)
e.leer_start1 = E.lector('START1', log)
e.leer_start2 = E.lector('START2', log)
e.pulso_start1 = E.pulsador(function() return GA_ESTADO.leer_start1() end)
e.pulso_start2 = E.pulsador(function() return GA_ESTADO.leer_start2() end)
if C.COMBO_AVISO then
	-- Por tipo UI, como salir: siguen el mapeo del mando que haya puesto.
	local arr, aba = E.lector('UI_UP', log), E.lector('UI_DOWN', log)
	local izq, der = E.lector('UI_LEFT', log), E.lector('UI_RIGHT', log)
	e.leer_dirs = function()
		return { arriba = arr(), abajo = aba(), izquierda = izq(), derecha = der() }
	end
end
if C.BLOQUEO_START > 0 then
	local b = E.bloqueo_start()
	if b then
		e.leer_start_fisico, e.bloquear_start, e.soltar_start = b.leer_fisico, b.bloquear, b.soltar
		e.deshaceres[#e.deshaceres + 1] = b.deshacer
	end
end

-- --- el contador de creditos de la RAM, si creditos.dat lo conoce ---
local entrada = MEM and MEM.entrada(C.TABLA, C.ROM)
local esp = entrada and MEM.espacio(entrada)
if MEM and not entrada then
	log('%s no esta en creditos.dat: estimare por las pulsaciones de START', C.ROM)
elseif entrada and not esp then
	log('creditos.dat apunta a %s/%s y no existe en esta maquina', entrada.cpu, entrada.espacio)
elseif esp then
	e.cred_space = esp
	e.leer_ram, e.escribir_ram = MEM.acceso(entrada, esp)
	if entrada.bcd then log('el contador de este juego va en BCD: se traduce al leerlo') end
	if not entrada.comprobada then
		log('direccion importada (sin comprobar): la pruebo con las monedas')
	end

	-- El barrido: una recreativa arranca sin creditos. Lo que la maquina traiga
	-- puesto sin pagar (la NVRAM de la sesion anterior, una moneda colada) se
	-- quita en cuanto la RAM es de fiar. Lo metido mientras la placa se asentaba
	-- es del jugador. Solo en direcciones comprobadas y nunca en free play.
	if C.LIMPIAR and entrada.comprobada and not FREEPLAY then
		e.limpiar = function(v)
			local suyos = GA_ESTADO.metidos
			if v > suyos then
				log('la maquina trae %d credito(s) y solo %d estan pagados: quito el resto', v, suyos)
				pcall(GA_ESTADO.escribir_ram, suyos)
			end
		end
	end

	FP.preparar_ram(entrada.comprobada)

	-- Con arranque tapado, quien decide cuando la RAM es de fiar es el fin del
	-- arranque (asentar_ya). El contador de frames queda como red por DETRAS
	-- del tope: si se asentara antes, el barrido escribiria un 0 en plena
	-- inicializacion y la deteccion de "listo" se creeria ese cero.
	e.memoria = MEM.contador{
		leer = e.leer_ram,
		asentar = (C.ARRANQUE > 0) and (C.ARRANQUE_MAX + C.ESTABLE + 120) or C.ASENTAR,
		al_asentar = e.limpiar,
		log = log,
	}
	if entrada.comprobada then
		log('creditos leidos de la memoria del juego: %s %s %04x', entrada.cpu, entrada.espacio, entrada.dir)
	elseif not e.freeplay_ram then
		-- Una importada (cheat) no se usa hasta que una moneda demuestre que
		-- ese byte es el contador. Mirar si arranca a 0 no vale: hay placas que
		-- guardan creditos en la NVRAM (Tapper).
		local ok, v = pcall(e.leer_ram)
		e.a_prueba = { antes = ok and v or nil, dir = entrada.dir }
	end
end

FP.montar()
ARR.montar()

-- --- el cuadro de aviso al salir con creditos dentro ---
if C.AVISAR and AV then
	e.aviso = AV.nuevo{
		espera = C.ESPERA_AVISO,
		guarda = C.GUARDA_AVISO,
		-- Con el contador comprobado, el cuadro dice el numero exacto. A prueba
		-- devuelve nil: anunciar el byte de una direccion sin comprobar seria
		-- peor que estimar.
		dentro = e.memoria and function()
			local g = GA_ESTADO
			if g.a_prueba then return nil end
			return g.memoria and g.memoria.dentro()
		end or nil,
		log = log,
	}
	log('aviso de creditos dentro de la maquina activo')
end

-- --- lo que se pinta encima del juego ---
-- register_frame_done ACUMULA callbacks y no se pueden quitar: si la placa se
-- reinicia se irian sumando pintores. Uno solo, que llama al del estado vigente.
e.pintor = PANT.pintor
if not GA_PINTOR_PUESTO then
	emu.register_frame_done(function()
		if GA_ESTADO and GA_ESTADO.pintor then GA_ESTADO.pintor() end
	end)
	GA_PINTOR_PUESTO = true
end

-- Para el panel y el demonio, tambien cuando no haya nada mas que vigilar.
F.juego_actual()
PAN.escribir_botones()

-- Atajo para los juegos en los que no hay nada que hacer cada frame. Los modos
-- de grabacion y el buzon del panel viven en por_frame: con ellos no se toma.
if (e.fase == 'fin') and not e.aviso and not e.memoria and not GRA.activo() and not C.PANEL_CMD then
	log('nada que vigilar')
	return
end

e.sub = emu.add_machine_frame_notifier(por_frame)

-- Si la placa se reinicia hay que cancelar esta suscripcion: si no, por_frame
-- correria DOS veces por frame sobre el estado nuevo.
do
	local sub = e.sub
	e.deshaceres[#e.deshaceres + 1] = function()
		if sub and sub.unsubscribe then sub:unsubscribe() end
	end
end
