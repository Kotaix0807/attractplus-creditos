-- grabar.lua - grabar video desde dentro de MAME. Dos modos, y NUNCA en la
-- cabina normal: solo corren si su variable de entorno esta puesta.
--
--   GA_GRABAR        videos.sh: graba el clip de muestra de un juego.
--   GA_GRABAR_TECLA  grabar.sh: el jugador graba su partida con una tecla.
--
-- Uso: local G = dofile(dir .. 'grabar.lua'); G.iniciar(K)
--      G.activo() -> hay algo que hacer cada frame; G.paso(); G.pintar(...)
local M = {}
local K

-- ── modo grabacion de video (SOLO cuando GA_GRABAR esta puesto) ────────────
--
-- Lo usa videos.sh para grabar el clip de gameplay sin malgastar tiempo. En la
-- cabina y en las pruebas GA_GRABAR no existe, asi que NADA de esto corre y el
-- arranque es el de siempre.
--
-- La idea la trajo Eloy: acelerar toda la carga a maxima velocidad (frameskip)
-- y grabar el AVI SOLO de la ventana del video, en vez de renderizar y escribir
-- los ~90 s entre el arranque y el segundo del gameplay para que ffmpeg los
-- tire. Se apoya en begin_recording de MAME (verificado en luaengine.cpp:2165),
-- que empieza a escribir el AVI a mitad de partida.
--
--   GA_GRABAR         segundo donde empieza el clip (= el 'video=' del juego)
--   GA_GRABAR_DURA    cuanto dura el clip (por defecto 12)
--   GA_GRABAR_MARGEN  segundos de estabilizacion antes de grabar (por defecto 2)
--   GA_GRABAR_ARCHIVO ruta ABSOLUTA del AVI de salida
--   GA_GRABAR_SKIP    frameskip durante la aceleracion (por defecto 11)
--
-- El tiempo se mide con emu.time() (segundos EMULADOS), no contando frames a 60:
-- Tapper corre a 30 Hz y Contra a 60,6, asi que contar frames se desviaria.
local GRABAR
do
	local s = os.getenv('GA_GRABAR')
	if s and tonumber(s) then
		GRABAR = {
			inicio  = tonumber(s),
			dura    = tonumber(os.getenv('GA_GRABAR_DURA')   or '') or 12,
			margen  = tonumber(os.getenv('GA_GRABAR_MARGEN') or '') or 2,
			skip    = tonumber(os.getenv('GA_GRABAR_SKIP')   or '') or 11,
			archivo = os.getenv('GA_GRABAR_ARCHIVO'),
			fase    = 'acelera',
		}
	end
end

local function paso_grabacion()
	local g = GRABAR
	local ok, t = pcall(emu.time)
	if not ok then return end
	local v = manager.machine.video

	if g.fase == 'acelera' then
		-- frameskip al maximo hasta un pelin antes del clip. Nada se graba aqui,
		-- asi que saltar el render no estropea el video, solo acelera la carga.
		pcall(function() v.frameskip = g.skip end)
		if t >= g.inicio - g.margen then
			pcall(function() v.frameskip = 0 end)   -- renderiza cada frame ya
			g.fase = 'estabiliza'
			K.log('grabacion: estabilizando en %.1fs (clip a los %ss)', t, g.inicio)
		end

	elseif g.fase == 'estabiliza' then
		if t >= g.inicio then
			pcall(function() v:begin_recording(g.archivo, 'avi') end)
			g.fase = 'graba'
			K.log('grabacion: EMPEZANDO clip en %.1fs -> %s', t, tostring(g.archivo))
		end

	elseif g.fase == 'graba' then
		if t >= g.inicio + g.dura then
			pcall(function() v:end_recording() end)
			g.fase = 'fin'
			K.log('grabacion: clip cerrado en %.1fs (%ss grabados)', t, g.dura)
			pcall(function() manager.machine:exit() end)
		end
	end
end

-- ── grabar MI partida, con una tecla (GA_GRABAR_TECLA) ─────────────────────
--
-- Pedido por Eloy el 2026-09-12: juego yo, encuentro un momento que vale la
-- pena, pulso una tecla y empieza a grabar; la misma tecla corta.
--
-- Es un modo APARTE del de arriba, y conviene no confundirlos:
--
--   GA_GRABAR        videos.sh: el instante lo decide arranque.dat, se acelera
--                    la carga y el emulador SALE solo al cerrar el clip.
--   GA_GRABAR_TECLA  esto: no decide nada. Ni acelera, ni tapa, ni sale. El
--                    jugador manda.
--
-- Los dos usan la misma API de MAME (begin_recording / end_recording) y el AVI
-- lleva el SONIDO dentro: el gestor de sonido alimenta la grabacion por su
-- cuenta (video_manager::add_sound_to_recording), asi que no hay que capturar
-- audio aparte ni sincronizar nada. Lo unico imprescindible es no lanzar el
-- emulador con '-sound none'.
--
--   GA_GRABAR_TECLA    token de la tecla; '1' significa el defecto
--   GA_GRABAR_ARCHIVO  prefijo ABSOLUTO; cada toma es <prefijo>N.avi
--
-- La tecla se lee con input:code_pressed, que es el estado CRUDO del teclado:
-- no pasa por el ioport del juego ni por la UI del emulador, asi que no hay que
-- mapear nada y no se pisa ninguna funcion de MAME. Por eso el defecto es
-- Pausa/Inter: comprobado contra inpttype.ipp, MAME no la usa para nada (y las
-- que parecian obvias si -- Insert es 'Fast Forward', Inicio/Fin/AvPag son de
-- su menu, ImprPant se la queda el escritorio).
local TECLA_DEFECTO = 'KEYCODE_PAUSE'
local TECLA
do
	local t = os.getenv('GA_GRABAR_TECLA')
	if t and t ~= '' and not GRABAR then
		TECLA = {
			token    = (t == '1') and TECLA_DEFECTO or t,
			prefijo  = os.getenv('GA_GRABAR_ARCHIVO') or 'toma-',
			grabando = false,
			-- Se arranca suponiendo la tecla PULSADA: si el jugador la tenia
			-- apretada al lanzar el juego, no queremos que eso cuente como un
			-- flanco y arranque una grabacion sola.
			antes    = true,
			tomas    = 0,
			desde    = 0,
			mensaje  = 0,
		}
	end
end

local function tecla_para()
	local g = TECLA
	if not (g and g.grabando) then return end
	pcall(function() manager.machine.video:end_recording() end)
	g.grabando = false
	local okt, t = pcall(emu.time)
	K.log('grabacion: toma %d cerrada (%.1fs)', g.tomas, okt and (t - g.desde) or 0)
end

local function paso_tecla()
	local g = TECLA

	local oki, inp = pcall(function() return manager.machine.input end)
	if not oki or not inp then return end

	if g.codigo == nil then
		local okc, c = pcall(function() return inp:code_from_token(g.token) end)
		-- code_from_token NO falla con un token mal escrito: devuelve un codigo
		-- INVALID que luego nunca se pulsa. O sea que una errata en la tecla
		-- seria un fallo mudo -- juegas media hora y no se ha grabado nada.
		-- Se comprueba dando la vuelta al token, que es lo unico que lo delata.
		local vuelta = okc and select(2, pcall(function() return inp:code_to_token(c) end))
		if not okc or not c or vuelta == 'INVALID' then
			K.log('AVISO: no entiendo la tecla %s; no se podra grabar', tostring(g.token))
			TECLA = nil
			return
		end
		g.codigo = c
		K.log('grabacion a mano: pulsa %s para empezar y para parar', g.token)
	end

	local okp, ahora = pcall(function() return inp:code_pressed(g.codigo) end)
	if not okp then return end

	-- Solo el FLANCO. Con el nivel a secas, tener la tecla pulsada medio segundo
	-- (que es lo normal) daria treinta arranques y treinta paradas.
	if ahora and not g.antes then
		if g.grabando then
			tecla_para()
			g.mensaje = 180        -- ~3 s de "guardada", para saber que corto
		else
			g.tomas = g.tomas + 1
			local fichero = string.format('%s%d.avi', g.prefijo, g.tomas)
			local okb = pcall(function()
				manager.machine.video:begin_recording(fichero, 'avi')
			end)
			if okb then
				local okt, t = pcall(emu.time)
				g.grabando, g.desde, g.mensaje = true, okt and t or 0, 0
				K.log('grabacion: toma %d empezada -> %s', g.tomas, fichero)
			else
				g.tomas = g.tomas - 1
				K.log('AVISO: no se pudo empezar a grabar en %s', fichero)
			end
		end
	end
	g.antes = ahora

	if g.mensaje > 0 then g.mensaje = g.mensaje - 1 end
end

function M.iniciar(contexto)
	K = contexto
	-- Salir a mitad de una toma dejaria el AVI sin cerrar. Se apunta en
	-- 'deshaceres': si la placa se reinicia, el notificador viejo se sumaria al
	-- nuevo (la averia de Elevator Action).
	if TECLA then
		pcall(function()
			local sub = emu.add_machine_stop_notifier(function() tecla_para() end)
			local d = K.estado().deshaceres
			d[#d + 1] = function()
				if sub and sub.unsubscribe then sub:unsubscribe() end
			end
		end)
	end
end

function M.activo() return (GRABAR or TECLA) and true or false end

function M.paso()
	if GRABAR then paso_grabacion() end
	if TECLA then paso_tecla() end
end

-- El rotulo de grabando. No entra en el video: begin_recording dibuja desde un
-- render target que solo lleva las vistas de PANTALLA (video.cpp,
-- create_snapshot_bitmap), no la capa de interfaz donde pintamos.
function M.pintar(contenedor, rotulo, color_rec, color_ok)
	if not TECLA then return end
	if TECLA.grabando then
		local okt, t = pcall(emu.time)
		rotulo(contenedor, string.format('* REC %ds',
			okt and math.floor(t - TECLA.desde) or 0), color_rec)
	elseif TECLA.mensaje > 0 then
		rotulo(contenedor, string.format('TOMA %d GUARDADA', TECLA.tomas), color_ok)
	end
end

return M
