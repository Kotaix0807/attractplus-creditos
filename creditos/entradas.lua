-- entradas.lua - leer y buscar los botones de la maquina.
--
-- Lo usan creditos.lua, panel.lua y freeplay.lua. El pulsador no habla con
-- MAME (recibe una funcion que lee el boton), asi que se prueba con lua a secas
-- (pruebas/prueba_pulsador.lua) y las pruebas en MAME pueden fingir una moneda
-- sustituyendo esa funcion.
local M = {}

-- Un boton que solo cuenta el FLANCO (se acaba de pulsar), con antirrebote.
--
-- Rebote: un microinterruptor abre y cierra varias veces en unos milisegundos
-- al pulsarlo, y como se muestrea una vez por frame eso se lee como varias
-- pulsaciones. 'hueco' son los frames que se ignoran tras una pulsacion buena.
-- p.veces cuenta las buenas y p.rebotes las descartadas.
function M.pulsador(leer, hueco)
	local p = {
		veces = 0,
		rebotes = 0,
		antes = false,
		espera = 0,
		hueco = math.max(0, math.floor(hueco or 0)),
		leer = leer,
	}

	-- Devuelve true en el frame en que se acaba de pulsar
	function p.frame()
		if p.espera > 0 then p.espera = p.espera - 1 end

		local ahora = p.leer() and true or false
		local flanco = ahora and not p.antes
		p.antes = ahora

		if not flanco then return false end

		if p.espera > 0 then
			p.rebotes = p.rebotes + 1
			return false
		end

		p.espera = p.hueco
		p.veces = p.veces + 1
		return true
	end

	return p
end

-- El campo de entrada de un token ("COIN1", "P2_BUTTON1"...). Se recorren
-- todos los puertos comparando por TIPO: port.fields se indexa por el nombre
-- TRADUCIDO, asi que "Coin 1" no existiria en una MAME en espanol. Se compara
-- tambien el jugador: P2_BUTTON1 tiene el mismo tipo que P1_BUTTON1.
-- Devuelve el campo y la etiqueta de su puerto, o nil.
function M.campo(token)
	local io_ = manager.machine.ioport
	local ok, tipo, jugador = pcall(function() return io_:token_to_input_type(token) end)
	if not ok or not tipo then return nil end
	for etiqueta, port in pairs(io_.ports) do
		for _, campo in pairs(port.fields) do
			if campo.type == tipo and (jugador == nil or campo.player == jugador) then
				return campo, etiqueta
			end
		end
	end
	return nil
end

-- Una funcion que dice si la tecla FISICA de ese tipo esta pulsada. Se lee con
-- type_pressed, que corre antes que la interfaz de MAME en el frame
-- (src/emu/video.cpp:282, justo tras input_update()): por eso el aviso puede
-- comerse la tecla de salir antes de que MAME la vea.
function M.lector(token, log)
	local io_ = manager.machine.ioport
	local ok, tipo = pcall(function() return io_:token_to_input_type(token) end)
	if not ok or not tipo then
		if log then log('token %s desconocido, ese boton no se vigila', token) end
		return function() return false end
	end
	return function() return io_:type_pressed(tipo) end
end

-- El START del juego cerrado mientras el aviso esta en pantalla. Sin esto, el
-- START con el que el jugador cierra el aviso ("seguir jugando") se cuela
-- tambien en la partida. Misma tecnica que el cerrojo de la moneda: se toca la
-- secuencia POR DEFECTO (set_default_input_seq no deja rastro en el .cfg), y se
-- guarda una copia de la EFECTIVA para leer el boton fisico aunque este cerrado.
-- Devuelve nil si no hay START, o { leer_fisico, bloquear, soltar, deshacer }.
function M.bloqueo_start()
	local entrada = manager.machine.input
	local starts = {}
	for _, tk in ipairs({ 'START1', 'START2' }) do
		local campo = M.campo(tk)
		if campo then
			local oke, efec = pcall(function() return emu.input_seq(campo:input_seq('standard')) end)
			local okd, def  = pcall(function() return emu.input_seq(campo:default_input_seq('standard')) end)
			if oke and okd and efec and def then
				starts[#starts + 1] = { campo = campo, leer = efec, defecto = def }
			end
		end
	end
	if #starts == 0 then return nil end

	local vacia = emu.input_seq()
	local echado = false
	local b = {}

	function b.leer_fisico()
		for _, s in ipairs(starts) do
			if entrada:seq_pressed(s.leer) then return true end
		end
		return false
	end

	local function poner(cerrado)
		for _, s in ipairs(starts) do
			pcall(function() s.campo:set_default_input_seq('standard', cerrado and vacia or s.defecto) end)
		end
	end

	function b.bloquear()
		if not echado then poner(true); echado = true end
	end

	function b.soltar()
		if echado then poner(false); echado = false end
	end

	-- Para 'deshaceres': si la placa se reinicia, el START tiene que quedar como estaba.
	function b.deshacer() poner(false) end

	return b
end

return M
