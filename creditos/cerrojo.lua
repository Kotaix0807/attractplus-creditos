-- cerrojo.lua - el boton de moneda cerrado cuando una moneda se perderia.
--
-- Dos razones para cerrarlo, y las dos son monedas que la placa tiraria:
--   * la placa esta ARRANCANDO (listo = false): durante su test de RAM/ROM
--     ignora las monedas. Sin esto, pulsar la moneda mientras carga acumulaba
--     creditos que nadie habia pagado (Q*bert llego a 52).
--   * la maquina esta LLENA (lleno() = true): ya tiene todos los creditos que
--     admite y la siguiente moneda se perderia (1943 se clava en 9).
--
-- Como se bloquea, que es lo delicado: NO con set_input_seq, que escribe
-- "NONE" en el .cfg del juego (ioport.cpp:2894) y ese fichero se guarda ANTES
-- de que se llame a los notificadores de salida (machine.cpp:440 vs :480), o
-- sea que salir con el cerrojo echado dejaria el boton muerto para siempre.
-- Se usa set_default_input_seq, que cambia m_seq y no toca live().cfg, que es
-- lo unico que se guarda. Al cerrar MAME no queda ni rastro.
--
-- Este modulo no habla con MAME a proposito: recibe las funciones de bloquear
-- y de soltar, asi que se prueba con 'lua' a secas (pruebas/prueba_cerrojo.lua).

local M = {}

-- op.listo     false mientras la placa arranca (se cambia desde fuera)
-- op.lleno     funcion: true si la maquina no admite mas creditos
-- op.bloquear  deja el campo sin secuencia
-- op.soltar    se la devuelve
-- op.log
function M.nuevo(op)
	op = op or {}

	local c = {
		echado     = nil,   -- nil: todavia no se ha decidido nada
		listo      = (op.listo ~= false),
		rechazadas = 0,
		lleno    = op.lleno or function() return false end,
		bloquear = op.bloquear or function() end,
		soltar   = op.soltar or function() end,
		log      = op.log or function() end,
	}

	-- Por que esta cerrado ahora: 'arrancando', 'lleno' o nil (abierto).
	function c.motivo()
		if not c.listo then return 'arrancando' end
		if c.lleno() then return 'lleno' end
		return nil
	end

	-- El jugador acaba de pulsar la moneda. Devuelve true si entra.
	-- El detector lee la secuencia original, asi que la pulsacion se ve
	-- tambien con el cerrojo echado: por eso se puede rechazar y contarla.
	function c.moneda()
		if c.echado or not c.listo then
			c.rechazadas = c.rechazadas + 1
			return false
		end
		return true
	end

	-- Una vez por frame, DESPUES de contar la moneda del frame: asi la ultima
	-- que cabe entra y el bloqueo empieza en ese mismo frame.
	function c.frame()
		local motivo = c.motivo()
		local hace_falta = (motivo ~= nil)
		if c.echado == hace_falta then return end
		c.echado = hace_falta
		if hace_falta then
			c.bloquear()
			c.log((motivo == 'arrancando') and 'la maquina esta arrancando: boton de moneda cerrado'
				or 'la maquina esta llena: boton de moneda cerrado')
		else
			c.soltar()
			c.log('el boton de moneda vuelve a funcionar')
		end
	end

	return c
end

return M
