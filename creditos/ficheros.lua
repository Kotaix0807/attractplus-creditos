-- ficheros.lua - lo que creditos.lua lee y escribe en ~/.attract.
--
-- El Lua de MAME no tiene sockets, asi que hablar con el demonio del monedero
-- (arduino/moneyBank.py) y con el panel web (panel/) va por ficheros:
--
--   monedero_switch  '1' la ranura acepta monedas, '0' cerrada   -> demonio
--   creditos_juego   creditos dentro de la maquina, en ASCII      -> panel
--   aviso_led        'off' | 'salir': LEDs durante el aviso      -> demonio
--   botones_juego    botones que usa el juego (lo escribe panel.lua) -> demonio
--   juego_actual     '<set>\t<titulo>'                           -> panel
--   monedas.log      una linea por moneda, para los ingresos     -> panel
--   panel_cmd        ordenes del panel que solo este Lua cumple  <- panel
--
-- Todo se escribe ATOMICO (temporal + rename): quien lee nunca ve medio
-- fichero. Ninguna funcion revienta: se llaman desde el callback de frame.
--
-- Uso:  local F = dofile(dir .. 'ficheros.lua')(C)   (C = config.lua)
return function(C)
	local F = {}

	-- Escribe 'texto' en 'ruta' de forma atomica. ruta nil = apagado.
	local function escribir(ruta, texto)
		if not ruta then return end
		local f = io.open(ruta .. '.tmp', 'wb')
		if not f then return end
		f:write(texto)
		f:close()
		os.rename(ruta .. '.tmp', ruta)
	end
	F.escribir = escribir

	function F.switch(v) escribir(C.SWITCH, v) end
	function F.creditos_juego(n) escribir(C.CREDITOS_JUEGO, tostring(n)) end

	-- 'off' | 'salir' | nil (nil borra el fichero: el aviso se cerro)
	function F.aviso_led(v)
		if not C.AVISO_LED then return end
		if v == nil then os.remove(C.AVISO_LED) return end
		escribir(C.AVISO_LED, v)
	end

	-- Una moneda (evento 'moneda'), un credito gratis del panel ('panel') o
	-- una partida jugada ('consumido') en el log de ingresos. Se anade al
	-- final: <epoch>\t<rom>\t<evento>\t<n>.
	function F.registrar_moneda(evento, cantidad)
		if not C.MONEDAS_LOG then return end
		local ok, f = pcall(io.open, C.MONEDAS_LOG, 'a')
		if ok and f then
			pcall(function()
				f:write(string.format('%d\t%s\t%s\t%d\n', os.time(), C.ROM, evento, cantidad))
			end)
			f:close()
		end
	end

	-- Lee y VACIA el buzon de ordenes del panel. Se renombra antes de leer
	-- (atomico): una orden que llegue mientras se procesa no se pierde.
	-- Devuelve una lista de lineas, o nil si no habia nada.
	function F.leer_panel_cmd()
		if not C.PANEL_CMD then return nil end
		local proc = C.PANEL_CMD .. '.proc'
		if not os.rename(C.PANEL_CMD, proc) then return nil end   -- no existia
		local f = io.open(proc, 'r')
		if not f then os.remove(proc) return nil end
		local lineas = {}
		for linea in f:lines() do
			-- Lua 5.5: la variable del for es const, la pelada va a otra local
			local t = linea:gsub('^%s+', ''):gsub('%s+$', '')
			if t ~= '' then lineas[#lineas + 1] = t end
		end
		f:close()
		os.remove(proc)
		return (#lineas > 0) and lineas or nil
	end

	-- El set y el titulo del juego en marcha, para el panel.
	function F.juego_actual()
		local ok, desc = pcall(function() return manager.machine.system.description end)
		escribir(C.JUEGO_ACTUAL, C.ROM .. '\t' .. ((ok and desc) or ''))
	end

	return F
end
