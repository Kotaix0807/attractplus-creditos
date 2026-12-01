-- arranque.lua - el arranque tapado y la NVRAM.
--
-- Durante su test de RAM/ROM la placa IGNORA las monedas, y su RAM todavia es
-- basura. Asi que mientras arranca: boton de moneda cerrado (cerrojo.listo),
-- pantalla en negro (la pinta pantalla.lua) y emulador sin freno, mudo y con
-- frameskip, para que dure un suspiro de tiempo real. Al terminar se deja todo
-- como estaba.
--
-- Los segundos que dura los pone arranque.dat por juego ('segundos=', en
-- segundos DEL JUEGO: acelerar no tapa mas carga, tapa la misma en menos
-- espera). Con auto=1 se alarga solo hasta detectar que la placa esta lista.
--
-- Uso: local A = dofile(dir .. 'arranque.lua'); A.iniciar(K); A.montar()
--      K = { C, log }
local M = {}
local K

function M.iniciar(contexto) K = contexto end

-- Cuando la placa esta lista de verdad (solo cuenta con auto=1).
--
-- Medido con Pac-Man trazando el byte 4e6e frame a frame: durante el test de
-- RAM va cambiando de patron (3, 10, 1, 8, 15...), a partir del frame 90 se
-- queda en 176 -- QUIETO pero todavia arrancando -- y en el 250 la placa lo
-- pone a 0. O sea que "lleva un rato quieto" NO vale: la senal buena es que el
-- contador este a CERO y se quede. La segunda regla (quieto mucho mas rato) es
-- para los juegos con NVRAM, que arrancan con creditos y nunca pasan por cero.
local function ya_arranco(e)
	local C = K.C
	if e.arranque_frames < C.ARRANQUE then return false end
	if not C.AUTO then return true end   -- el plazo del fichero no se discute

	if e.arranque_frames >= C.ARRANQUE_MAX then
		K.log('arranque: se acabo el plazo de %d frames, abro el boton', C.ARRANQUE_MAX)
		return true
	end

	-- Sin contador conocido solo queda el reloj, y se espera bastante mas:
	-- sin freno no cuesta tiempo real.
	if not e.leer_ram then
		return e.arranque_frames >= C.ARRANQUE_SIN
	end

	if (e.ultimo_ram == 0) and (e.estable >= C.ESTABLE) then
		K.log('arranque: el contador lleva %d frames a cero, la placa esta lista', e.estable)
		return true
	end

	if e.estable >= (C.ESTABLE * 3) then
		K.log('arranque: el contador lleva %d frames quieto en %s, lo doy por listo',
			e.estable, tostring(e.ultimo_ram))
		return true
	end

	return false
end

-- Deja el emulador como estaba y abre el boton. Se llama una sola vez.
function M.fin()
	local e = K.estado()
	if not e.arranque then return end
	e.arranque = false

	-- Ahora la RAM ya es de fiar: se cierra el asentamiento del contador (que
	-- dispara la limpieza de creditos no pagados) en el momento bueno. Por
	-- frames no vale: el propio barrido escribia un 0 y la deteccion de "lleva
	-- 120 frames a cero" se lo creia.
	if e.memoria then pcall(e.memoria.asentar_ya) end

	-- La gracia del barrido: si los creditos de la NVRAM aparecen un pelin
	-- DESPUES de este punto (defender), que no se escapen. Se apunta cuantas
	-- pulsaciones fisicas iba: una posterior (contada o rechazada) la desarma.
	if e.limpiar and (K.C.GRACIA > 0) then
		e.gracia = K.C.GRACIA
		e.gracia_veces0 = e.pulso_moneda and e.pulso_moneda.veces or 0
	end

	if e.turbo then
		local t = e.turbo
		pcall(function() t.video.throttled = t.throttled end)
		pcall(function() t.video.throttle_rate = t.rate end)
		pcall(function() t.video.frameskip = t.frameskip end)
		if t.sonido then pcall(function() t.sonido.system_mute = t.mudo end) end
		e.turbo = nil
	end

	if e.cerrojo then e.cerrojo.listo = true end
	K.log('arranque terminado: la maquina acepta monedas')
end

-- El paso del frame.
function M.paso(e)
	if not e.arranque then return end
	local C = K.C
	e.arranque_frames = e.arranque_frames + 1

	-- barrido=N: quitar los creditos de la NVRAM ANTES de que la placa pinte
	-- su rotulo largo. Aqui dentro la pantalla esta en negro y el boton
	-- cerrado: no hay nada del jugador que respetar todavia.
	if (C.BARRIDO_PRONTO > 0) and not e.barrido_pronto
		and (e.arranque_frames >= C.BARRIDO_PRONTO) and e.limpiar and e.leer_ram then
		local okb, vb = pcall(e.leer_ram)
		if okb and (type(vb) == 'number') then
			e.barrido_pronto = true
			K.log('barrido adelantado al frame %d (barrido=N): la placa todavia '
				.. 'no ha pintado el rotulo', e.arranque_frames)
			e.limpiar(vb)
		end
	end

	if e.leer_ram then
		local okr, v = pcall(e.leer_ram)
		if okr and (type(v) == 'number') then
			if v == e.ultimo_ram then
				e.estable = e.estable + 1
			else
				e.estable, e.ultimo_ram = 0, v
			end
		end
	end

	if ya_arranco(e) then
		K.log('arranque terminado en el frame %d', e.arranque_frames)
		M.fin()
	end
end

-- Al arrancar el script: NVRAM, y si hay arranque, tapar y acelerar.
function M.montar()
	local C, log, e = K.C, K.log, K.estado()

	-- nvram=0: no guarda la NVRAM al salir. Evita GUARDAR, no cargar: el
	-- fichero viejo hay que borrarlo una vez a mano.
	if not C.GUARDAR_NVRAM then
		local ok, err = pcall(function()
			local o = manager.machine.options.entries['nvram_save']
			if o then o:value(false) end
		end)
		if ok then
			log('nvram=0: esta partida no guardara su NVRAM (ni creditos ni puntuaciones)')
		else
			log('no pude apagar el guardado de NVRAM: %s', tostring(err))
		end
	end

	if C.ARRANQUE <= 0 then
		-- La velocidad se aplica DURANTE la ventana de arranque: sin ventana no
		-- hay nada. Error facil al ajustar.
		if C.VELOCIDAD_PCT ~= 100 then
			log('OJO: segundos=0, asi que no hay arranque y la velocidad NO se aplica. '
				.. 'Para ver la velocidad, pon segundos>0 y negro=0')
		end
		return
	end

	e.arranque = true
	if e.cerrojo then e.cerrojo.listo = false end

	if C.TURBO then
		local ok, v = pcall(function() return manager.machine.video end)
		if ok and v then
			e.turbo = { video = v, throttled = v.throttled, rate = v.throttle_rate,
				frameskip = v.frameskip }

			-- Mudo tambien: el test de arranque pita, y sin freno pitaria en agudo.
			local oks, sn = pcall(function() return manager.machine.sound end)
			if oks and sn then
				e.turbo.sonido, e.turbo.mudo = sn, sn.system_mute
				pcall(function() sn.system_mute = true end)
			end

			if C.VELOCIDAD == 0 then
				pcall(function() v.throttled = false end)
			else
				pcall(function() v.throttle_rate = C.VELOCIDAD end)
			end
			if C.FRAMESKIP > 0 then
				pcall(function() v.frameskip = C.FRAMESKIP end)
			end

			-- Copia local: cuando esto se ejecute, GA_ESTADO ya sera otro.
			local t = e.turbo
			e.deshaceres[#e.deshaceres + 1] = function()
				pcall(function() t.video.throttled = t.throttled end)
				pcall(function() t.video.throttle_rate = t.rate end)
				pcall(function() t.video.frameskip = t.frameskip end)
				if t.sonido then pcall(function() t.sonido.system_mute = t.mudo end) end
			end
		end
	end

	local reales = (C.VELOCIDAD_PCT == 0) and '?'
		or string.format('%.1f', (C.ARRANQUE / 60.0) / (C.VELOCIDAD_PCT / 100.0))
	log('arranque %s: %.1f s de juego%s, emulador %s -> unos %s s de espera real',
		C.NEGRO and 'tapado' or 'SIN tapar (negro=0)',
		C.ARRANQUE / 60.0,
		C.AUTO and string.format(' (minimo; se alarga solo hasta %.1f s)', C.ARRANQUE_MAX / 60.0) or '',
		(not e.turbo) and 'sin tocar'
			or ((C.VELOCIDAD_PCT == 0) and 'sin freno' or string.format('al %d%%', C.VELOCIDAD_PCT)),
		reales)
end

return M
