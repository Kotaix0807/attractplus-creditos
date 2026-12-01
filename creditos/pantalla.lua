-- pantalla.lua - lo que se pinta encima del juego, cada frame.
--
--   * durante el arranque: pantalla en negro (y '>> CARGANDO' con indicador=1)
--   * el contador CREDITOS N / JUEGO GRATIS, si el numero es de verdad
--   * el rotulo de grabando (grabar.lua)
--   * el cuadro de aviso al salir con creditos dentro (aviso.lua)
--
-- Va en frame_done (el sitio para superponer, luaengine.cpp:809) y en el
-- contenedor de la INTERFAZ (render.ui_container), no en el de la pantalla: el
-- de la pantalla se rota con el juego y en un vertical el texto salia tumbado.
-- Coordenadas 0..1. OJO al verificar: screen:snapshot() NO captura esta capa;
-- hay que capturar la ventana.
--
-- Uso: local S = dofile(dir .. 'pantalla.lua'); S.iniciar(K); S.pintor()
--      K = { C, G (grabar.lua), freeplay, rotulo_gratis }
local M = {}
local K

function M.iniciar(contexto) K = contexto end

-- Colores (0xAARRGGBB de MAME)
local COLOR_BORDE  = 0xff1030AA
local COLOR_FONDO  = 0xff000000
local COLOR_TEXTO  = 0xffffffff
local COLOR_TITULO = 0xffffdd44
local COLOR_NEGRO  = 0xff000000
local COLOR_INDICADOR = 0xff44ff44
local COLOR_REC    = 0xffff4444   -- el punto rojo de grabando
local PASO = 0.075                -- alto de linea, en fraccion de pantalla

local MARGEN_X, MARGEN_Y = 0.010, 0.006

-- Rotulo con el recuadro PEGADO al texto, en la posicion 'pos' (dos letras):
--   1a: s=arriba (superior), i=abajo (inferior)
--   2a: d=derecha (def), i=izquierda, c=centro
-- Asi el contador CREDITOS/JUEGO GRATIS se puede mover a donde no estorbe
-- (ajuste contador_pos por juego en el plugin Arranque).
local function rotulo(contenedor, texto, color, pos, px, py)
	pos = (pos or 'sd'):lower()
	local ancho, alto = 0.39, 0.030

	local okw, w = pcall(function() return manager.ui:get_string_width(texto) end)
	if okw and (type(w) == 'number') and (w > 0) then ancho = w end

	local okh, h = pcall(function() return manager.ui.line_height end)
	if okh and (type(h) == 'number') and (h > 0) then alto = h end

	local bw = ancho + (2 * MARGEN_X)   -- ancho del recuadro, pegado al texto
	local bh = alto + (2 * MARGEN_Y)
	local borde = 0.015                 -- separacion del borde de la pantalla

	local lado = pos:sub(2, 2)
	local x0
	if lado == 'i' then x0 = borde
	elseif lado == 'c' then x0 = math.max(0.0, 0.5 - (bw / 2))
	else x0 = math.max(0.0, 1.0 - borde - bw) end   -- 'd' o cualquier otra: derecha

	local y0 = (pos:sub(1, 1) == 'i') and (1.0 - borde - bh) or borde

	-- Ajuste fino por ejes (contador_x/contador_y), en % de pantalla. Cada eje
	-- manda sobre su mitad del preset; se recorta para que el recuadro no se
	-- salga de la pantalla.
	if type(px) == 'number' then x0 = math.max(0.0, math.min(px / 100, 1.0 - bw)) end
	if type(py) == 'number' then y0 = math.max(0.0, math.min(py / 100, 1.0 - bh)) end

	contenedor:draw_box(x0, y0, x0 + bw, y0 + bh, COLOR_FONDO, COLOR_FONDO)
	contenedor:draw_text(x0 + MARGEN_X, y0 + MARGEN_Y, texto, color or COLOR_INDICADOR)
end

-- Atajo para los indicadores que SIEMPRE van arriba a la derecha (carga, REC).
local function rotulo_derecha(contenedor, texto, color)
	rotulo(contenedor, texto, color, 'sd')
end

function M.pintor()
	local e, C = K.estado(), K.C

	local ok, contenedor = pcall(function() return manager.machine.render.ui_container end)
	if not ok or not contenedor then return end

	-- Arranque: se tapa la pantalla entera. El juego esta haciendo su test de
	-- RAM/ROM y no hay nada que ver; ademas asi el jugador no se pone a pulsar
	-- la moneda contra una placa que la va a ignorar.
	if e.arranque then
		if C.NEGRO then
			contenedor:draw_box(0.0, 0.0, 1.0, 1.0, COLOR_NEGRO, COLOR_NEGRO)
		end

		if C.INDICADOR then
			local etiqueta = (not e.turbo) and 'CARGANDO'
				or ((C.VELOCIDAD_PCT == 0) and '>> CARGANDO SIN FRENO'
					or string.format('>> CARGANDO AL %d%%', C.VELOCIDAD_PCT))

			rotulo_derecha(contenedor, etiqueta, COLOR_INDICADOR)
		end

		if C.NEGRO then return end
	end

	-- Contador de creditos, arriba a la derecha. Solo si sabemos el numero de
	-- verdad: hace falta que la direccion de creditos.dat este comprobada
	-- (e.memoria sobrevive) y que ya no este a prueba (e.a_prueba == nil, que
	-- es una importada sin comprobar). Con el contador asentado, dentro()
	-- devuelve nil hasta que la RAM es de fiar, asi que tampoco se pinta basura
	-- durante el arranque de la placa.
	--
	-- Durante el arranque tapado no se pinta: ahi la moneda esta cerrada y
	-- ademas el sitio lo ocupa el indicador de carga.
	if C.CONTADOR and not e.arranque then
		if K.freeplay then
			-- En free play el rotulo lo dice claro, para TODOS los juegos.
			rotulo(contenedor, K.rotulo_gratis, COLOR_INDICADOR, C.CONTADOR_POS, C.CONTADOR_X, C.CONTADOR_Y)
		elseif e.memoria and not e.a_prueba then
			local n = e.memoria.dentro()
			if n and n > 0 then
				rotulo(contenedor, string.format('CREDITOS %d', n), COLOR_INDICADOR, C.CONTADOR_POS, C.CONTADOR_X, C.CONTADOR_Y)
			end
		end
	end

	-- Grabando MI partida (grabar.sh): hay que VER que esta puesto.
	K.G.pintar(contenedor, rotulo_derecha, COLOR_REC, COLOR_INDICADOR)

	local a = e.aviso
	if not a or not a.visible() then return end

	-- Fade de entrada (~0.08 s): el alfa sube con los primeros frames.
	local frame_actual = math.min(a.reloj or 0, 5)
	local alfa = math.floor((frame_actual / 5) * 0xFF)
	local function con_alfa(c) return (alfa << 24) | (c & 0x00FFFFFF) end

	-- Modo combinacion: menos texto y, en el centro, las cuatro flechas en
	-- cajas que se encienden en verde segun el jugador acierta la secuencia
	-- (arriba abajo izquierda derecha). Es lo que pidio Eloy: claro, sin
	-- hacer pensar, con las flechas destacadas.
	if a.combo_on then
		-- Advertencia de lo que se pierde al salir. Con direccion conocida se
		-- afirma el numero; estimando, no.
		local n = a.dentro()
		local perdida
		if a.seguro() then
			perdida = (n == 1) and 'SI SALES DEL JUEGO PIERDES TU CREDITO'
				or string.format('SI SALES DEL JUEGO PIERDES TUS %d CREDITOS', n)
		else
			perdida = 'SI SALES DEL JUEGO PUEDES PERDER TUS CREDITOS'
		end
		local CW, CH, G = 0.12, 0.10, 0.025
		local filaw = 4 * CW + 3 * G
		local xi = (1.0 - filaw) / 2
		local H = PASO * 4.9 + CH + 0.04
		local y0 = (1.0 - H) / 2
		contenedor:draw_box(0.06, y0, 0.94, y0 + H, con_alfa(COLOR_BORDE), con_alfa(COLOR_FONDO))

		local y = y0 + PASO * 0.45
		contenedor:draw_text('center', y, 'ADVERTENCIA', con_alfa(COLOR_TITULO))
		y = y + PASO
		contenedor:draw_text('center', y, perdida, con_alfa(COLOR_TEXTO))
		y = y + PASO + 0.02

		-- Orden de la combinacion: arriba, abajo, izquierda, derecha.
		local glifos = { '\u{2191}', '\u{2193}', '\u{2190}', '\u{2192}' }
		for i = 1, 4 do
			local x = xi + (i - 1) * (CW + G)
			local hecho = i <= a.combo
			local fondo = hecho and 0xff1a7a1a or 0xff262626   -- verde encendido / gris apagado
			local borde = hecho and 0xff40ff40 or 0xff555555
			contenedor:draw_box(x, y, x + CW, y + CH, con_alfa(borde), con_alfa(fondo))
			local g = glifos[i]
			local w = 0.03
			local okw, ww = pcall(function() return manager.ui:get_string_width(g) end)
			if okw and type(ww) == 'number' and ww > 0 then w = ww end
			contenedor:draw_text(x + (CW - w) / 2, y + (CH - PASO) / 2 + 0.012, g,
				con_alfa(hecho and 0xffffffff or 0xffaaaaaa))
		end
		y = y + CH + 0.02
		contenedor:draw_text('center', y, 'REALIZA LA COMBINACION Y PULSA SALIR', con_alfa(COLOR_TEXTO))
		y = y + PASO
		contenedor:draw_text('center', y, 'START PARA VOLVER AL JUEGO', con_alfa(0xffaaaaaa))
		return
	end

	local lineas = a.lineas()
	local alto = PASO * (#lineas + 1)
	local y0 = (1.0 - alto) / 2

	contenedor:draw_box(0.06, y0, 0.94, y0 + alto, con_alfa(COLOR_BORDE), con_alfa(COLOR_FONDO))

	for i, texto in ipairs(lineas) do
		if texto ~= '' then
			contenedor:draw_text('center', y0 + (PASO * (i - 0.5)) + (PASO * 0.25),
				texto, (i == 1) and COLOR_TITULO or COLOR_TEXTO)
		end
	end
end

return M
