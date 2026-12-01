-- precio.lua - la tarifa de ESTE arranque: cuantas monedas por credito, o gratis.
--
-- Manda, por este orden:
--   1. ~/.attract/tarifa_juego/<set>   la tarifa de ese juego (la pone el panel)
--   2. ~/.attract/tarifa_global        la de todos ('freeplay' o pesos)
--   3. GA_TARIFA (1c1c por defecto)    deja el DIP de tarifa en 1 moneda/1 credito
-- El analisis de los textos de los DIP es de tarifa.lua; aqui se decide y se
-- escriben los DIP.
--
-- LA PLACA LEE LA TARIFA AL ARRANCAR EN FRIO: cambiar el DIP ahora no vale para
-- esta partida (medido con Pac-Man y mwalk). Por eso, si algun DIP cambio, se
-- reinicia la maquina (hard_reset): MAME guarda el .cfg, monta la maquina otra
-- vez y relanza creditos.lua, que ya encuentra los DIP bien. Un soft_reset NO
-- basta (mwalk ve la RAM ya inicializada y no relee).
--
-- Uso:  local r = dofile(dir .. 'precio.lua').preparar(C, T, FP, log)
--       r = { monedas_por, creditos_por, gratis, freeplay, freeplay_dip,
--             dip_cambiado }   (el reinicio lo hace creditos.lua: las globales
--             del script de arranque no son las de este modulo)
local M = {}

-- Foto de todos los DIP, para saber si la tarifa ha cambiado alguno.
local function foto_dips()
	local f = {}
	for tag, port in pairs(manager.machine.ioport.ports) do
		for nombre, campo in pairs(port.fields) do
			if campo.type_class == 'dipswitch' then
				f[tag .. '|' .. nombre .. '|' .. campo.mask] = campo.user_value
			end
		end
	end
	return f
end

function M.preparar(C, T, FP, log)
	local TARIFA, FREEPLAY_N, ruta_attract = C.TARIFA, C.FREEPLAY_N, C.ruta_attract
	local GLOBAL_TARIFA            -- 'freeplay', monedas por credito, o nil
	local FREEPLAY_DIP = false     -- el free play lo da un DIP de la placa

	-- Deja el DIP en 1 moneda/1 credito. La placa lee la tarifa al arrancar (medido
	-- con Pac-Man), asi que cambiarlo aqui no bastaria para esta partida: por eso,
	-- si algun DIP cambia, mas abajo se reinicia la maquina (hard_reset) y la placa
	-- arranca ya con la tarifa nueva.
	local function fijar_1c1c(dip, gratis)
		local valor = T.valor_1c1c(dip)
		if not valor then
			log('este juego no ofrece 1 moneda/1 credito, solo compenso')
			return
		end

		if dip.campo.user_value == valor then
			log('el DIP ya estaba en 1 moneda/1 credito')
			return
		end

		-- Antes, si el DIP estaba en FREE PLAY se dejaba quieto ("respeto el free
		-- play manual"). Pero el free play lo manda ahora la tarifa global, asi que un
		-- Coinage pegado en Free Play de una sesion gratis anterior se quedaba gratis
		-- para siempre al volver a tarifa normal. Ahora SE REVIERTE a 1c1c.
		if gratis then
			log('el DIP estaba en FREE PLAY; lo devuelvo a 1 moneda/1 credito')
		end

		dip.campo.user_value = valor
		log('DIP dejado en 1 moneda/1 credito (valor %s); el reinicio de abajo hace '
			.. 'que la placa lo lea ya en este arranque',
			tostring(valor))
	end

	-- Tarifa GLOBAL (opcion del panel, para TODOS los juegos a la vez): fichero
	-- ~/.attract/tarifa_global con 'freeplay' o un numero de PESOS (100 = 1
	-- moneda/credito, 200 = 2 monedas/credito...). Vacio o ausente = sin tarifa
	-- global, manda GA_TARIFA de siempre. GA_TARIFA_GLOBAL='off' lo apaga.
	local function parse_tarifa(t)
		t = (t or ''):gsub('%s+', ''):lower()
		if t == '' then return nil end
		if t == 'freeplay' or t == 'free' then return 'freeplay' end
		local pesos = tonumber(t)
		if pesos and pesos >= 100 then
			return math.max(1, math.floor(pesos / 100))   -- monedas por credito
		end
		log('tarifa no se entiende: %s (espero freeplay o pesos >=100)', t)
		return nil
	end

	local function tarifa_de_fichero(ruta)
		if not ruta then return nil end
		local f = io.open(ruta, 'r')
		if not f then return nil end
		local t = f:read('l')
		f:close()
		return parse_tarifa(t)
	end

	-- La tarifa POR JUEGO manda sobre la global: ~/.attract/tarifa_juego/<rom> (el
	-- panel lo escribe al fijar la tarifa de un juego). Asi, con el free play global
	-- puesto, un juego con tarifa propia sigue cobrando (y al reves). Borrar ese
	-- fichero devuelve el juego a la tarifa global. GA_TARIFA_GLOBAL='off' apaga ambas.
	local function leer_tarifa()
		if os.getenv('GA_TARIFA_GLOBAL') == 'off' then return nil end
		local rom = emu.romname and emu.romname() or ''
		if rom ~= '' then
			local casa = os.getenv('HOME') or '.'
			local pj = tarifa_de_fichero(casa .. '/.attract/tarifa_juego/' .. rom)
			if pj ~= nil then
				log('tarifa por juego (%s) manda sobre la global', rom)
				return pj
			end
		end
		return tarifa_de_fichero(ruta_attract('tarifa_global', 'GA_TARIFA_GLOBAL'))
	end


	-- Devuelve monedas_por_tanda, creditos_por_tanda, es_gratis
	local function tarifa_vigente()
		if (TARIFA == 'off') or not T then
			return 1, 1, false
		end

		local dip = T.buscar_dip()

		-- Al NO estar en free play global (tarifa de pago, en pesos o normal), hay que
		-- DESHACER el free play del DIP SUELTO (KOF/Neo Geo, qbert, CPS...): si no, se
		-- queda en On para siempre y esos juegos siguen gratis. Los Coinage los reajusta
		-- la logica de tarifa de mas abajo (1c1c / N monedas).
		if GLOBAL_TARIFA ~= 'freeplay' and T.quitar_freeplay() then
			log('sin free play global: quito el/los DIP suelto(s) de free play')
		end

		-- La tarifa GLOBAL manda sobre el DIP guardado y sobre GA_TARIFA.
		if GLOBAL_TARIFA == 'freeplay' then
			-- Free Play por DIP alla donde la placa lo ofrezca (dipswitch suelto,
			-- Coinage que no era el elegido, o Coin A+B a la vez). Si lo hay, MANDA
			-- el DIP: NO se mantiene credito por RAM (taparia el rotulo FREE PLAY).
			if T.aplicar_freeplay() then
				FREEPLAY_DIP = true
				log('tarifa global FREE PLAY: DIP(s) a partida gratis')
			else
				-- Sin DIP de free play utilizable (o excluido en SIN_DIP_FREEPLAY). Por si
				-- quedo un Free Play guardado en el .cfg, se quita: en polepos el "Coin A =
				-- Free Play" dispara su AUTO START (arranca carreras solo). Se deja la tarifa
				-- en monedas y se mantiene el credito por RAM; el jugador arranca.
				if T.quitar_freeplay() then
					log('tarifa global FREE PLAY: quito el free play de DIP guardado (lo mantengo por RAM)')
				end
				log('tarifa global FREE PLAY: sin DIP; mantengo %d credito(s) por RAM si se puede', FREEPLAY_N)
			end
			return 1, 1, true
		elseif type(GLOBAL_TARIFA) == 'number' then
			if dip then
				local v = T.valor_monedas(dip, GLOBAL_TARIFA)
				if v then
					dip.campo.user_value = v
					log('tarifa global: %d moneda(s)/credito por DIP (valor %s)', GLOBAL_TARIFA, tostring(v))
				else
					log('tarifa global: este juego no ofrece %d moneda(s)/credito, solo compenso', GLOBAL_TARIFA)
				end
			else
				log('tarifa global: sin DIP, compenso %d moneda(s)/credito', GLOBAL_TARIFA)
			end
			return GLOBAL_TARIFA, 1, false
		end

		if not dip then
			log('no encuentro DIP de tarifa, una moneda por credito')
			return 1, 1, false
		end

		local texto = T.ajuste_actual(dip)
		log('DIP de tarifa: %s [%s] = [%s]', dip.etiqueta, dip.nombre, tostring(texto))

		local monedas_por, creditos_por, gratis = T.partir(texto)

		if TARIFA == '1c1c' then
			fijar_1c1c(dip, gratis)
		end

		if gratis then
			log('partida gratis')
			return 1, 1, true
		end

		if not monedas_por or (creditos_por == 0) then
			log('ajuste actual no interpretable, una moneda por credito')
			return 1, 1, false
		end

		if T.con_premio(texto) then
			log('ojo: esta tarifa premia acumular monedas, el juego puede dar mas '
				.. 'creditos de los pedidos. Pasa poner_1c1c.lua sobre este juego')
		end

		return monedas_por, creditos_por, false
	end


	GLOBAL_TARIFA = leer_tarifa()
	local freeplay = (GLOBAL_TARIFA == 'freeplay')

	local antes = foto_dips()
	local monedas_por, creditos_por, gratis = tarifa_vigente()
	FP.coinage(freeplay, log)

	local cambio = false
	for k, v in pairs(foto_dips()) do
		if antes[k] ~= v then cambio = true end
	end
	return { monedas_por = monedas_por, creditos_por = creditos_por, gratis = gratis,
		freeplay = freeplay, freeplay_dip = FREEPLAY_DIP, dip_cambiado = cambio }
end

return M
