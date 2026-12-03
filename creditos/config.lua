-- config.lua - todos los ajustes de creditos.lua, en un sitio.
--
-- Dos fuentes, y la primera manda:
--   1. variables de entorno GA_* (en FRAMES, como las usan las pruebas)
--   2. arranque.dat, por juego (en SEGUNDOS, que es como piensa una persona),
--      con una linea 'defecto' para todos
-- Precedencia: entorno > linea del juego > linea 'defecto' > valor de aqui.
--
-- Uso:  local C = dofile(dir .. 'config.lua')(dir, log, AJU)
-- AJU es ajustes.lua ya cargado (o nil: entonces solo cuenta el entorno).
--
-- Variables de entorno (todas opcionales):
--   GA_TARIFA    1c1c | auto | off   (por defecto 1c1c)
--       1c1c  deja el DIP de tarifa en 1 moneda/1 credito. MAME lo guarda en
--             su .cfg, asi que el cambio es permanente.
--       auto  no toca el DIP; lee la tarifa que haya y la tiene en cuenta.
--       off   una moneda por credito, sin mirar los DIP.
--   GA_TARIFA_GLOBAL  fichero de la tarifa global (~/.attract/tarifa_global):
--                'freeplay' o pesos (100=1 moneda/credito, 200=2...). Manda
--                sobre GA_TARIFA. 'off' la ignora. Lo escribe el panel web.
--   GA_VIGILAR   0 para no contar las monedas del jugador
--   GA_AVISO     0 para no avisar al salir con creditos dentro
--   GA_AVISO_ESPERA  frames que el cuadro aguanta en pantalla (300)
--   GA_AVISO_GUARDA  frames en que no se acepta confirmar tras pintarlo (15)
--   GA_AVISO_COMBO   0 para confirmar la salida con salir x2 en vez de la
--                    combinacion arriba-abajo-izquierda-derecha + salir
--   GA_AVISO_START   frames que se cierra el START tras el aviso (12)
--   GA_TOPE      maximo que se escribe en el contador (9)
--   GA_TABLA     fichero de direcciones (creditos.dat de al lado)
--   GA_PULSO     frames con la moneda pulsada al insertarla nosotros (8)
--   GA_HUECO     frames de separacion entre esas monedas (8)
--   GA_COMPROBAR frames para ver si la moneda llego; si no, se descuenta (90)
--   GA_CONFIRMAR frames para confirmar una direccion importada (45)
--   GA_ANTIRREBOTE frames que se ignoran tras una moneda, contra el rebote (8)
--   GA_LIMPIAR   0 para no quitar los creditos que la maquina trae puestos
--   GA_GRACIA    frames tras el arranque en que se sigue barriendo (600)
--   GA_ASENTAR   frames que se deja asentar la RAM antes de contar (180)
--   GA_CERROJO   0 para no cerrar el boton de moneda nunca
--   GA_FILTRO    0 para que el juego lea el boton de moneda sin filtrar
--   GA_MONEDA    token de la entrada de moneda (COIN1)
--   GA_VERBOSO   1 para mensajes de diagnostico (lo lee creditos.lua)
--   Y las del arranque, que tambien van en arranque.dat (ver abajo):
--   GA_ARRANQUE, GA_ARRANQUE_MAX, GA_ARRANQUE_SIN, GA_ESTABLE, GA_VELOCIDAD,
--   GA_NEGRO, GA_INDICADOR, GA_AUTO, GA_TURBO, GA_FRAMESKIP, GA_BARRIDO,
--   GA_LIMITE, GA_CONTADOR*, GA_FREEPLAY, GA_VIDA, GA_AJUSTES
--   Ficheros de ~/.attract (cada uno se apaga con =off): GA_MONEDERO_SWITCH,
--   GA_CREDITOS_JUEGO, GA_AVISO_LED, GA_PANEL_CMD, GA_MONEDAS_LOG,
--   GA_JUEGO_ACTUAL, GA_BOTONES_JUEGO.

return function(MI_DIR, log, AJU)
	local C = {}
	C.ROM = emu.romname and emu.romname() or ''

	local function num(nombre, defecto)
		-- 'nombre' puede venir nil: hay ajustes que solo existen en
		-- arranque.dat. os.getenv(nil) revienta.
		if not nombre then return defecto end
		local v = tonumber(os.getenv(nombre) or '')
		return v and math.floor(v) or defecto
	end

	local function apagado(var) return os.getenv(var) == '0' end

	-- Ruta de un fichero de ~/.attract: GA_X=off lo apaga, GA_X=ruta lo cambia.
	local function ruta_attract(nombre, var)
		local v = os.getenv(var)
		if v == 'off' then return nil end
		if v and v ~= '' then return v end
		return (os.getenv('HOME') or '.') .. '/.attract/' .. nombre
	end
	C.ruta_attract = ruta_attract

	-- --- lo que solo va por entorno ---
	C.PULSO   = math.max(1, num('GA_PULSO', 8))
	C.HUECO   = math.max(1, num('GA_HUECO', 8))
	C.TOKEN   = os.getenv('GA_MONEDA') or 'COIN1'
	C.TARIFA  = (os.getenv('GA_TARIFA') or '1c1c'):lower()
	C.VIGILAR = not apagado('GA_VIGILAR')
	C.AVISAR  = not apagado('GA_AVISO')
	C.ESPERA_AVISO = math.max(30, num('GA_AVISO_ESPERA', 300))
	-- Un segundo flanco de la tecla de salir en estos frames es rebote de la
	-- primera pulsacion, no una confirmacion (ver aviso.lua).
	C.GUARDA_AVISO = math.max(0, num('GA_AVISO_GUARDA', 15))
	C.COMBO_AVISO  = not apagado('GA_AVISO_COMBO')
	C.BLOQUEO_START = math.max(0, num('GA_AVISO_START', 12))   -- ~0,2 s
	C.ASENTAR   = math.max(0, num('GA_ASENTAR', 180))           -- ~3 s
	-- Plazo para ver si la moneda llego al contador; si no, no se le cuenta al
	-- jugador (y si el contador ni se movio, la placa esta llena).
	C.COMPROBAR = math.max(0, num('GA_COMPROBAR', 90))          -- ~1,5 s
	-- Plazo para CONFIRMAR una direccion importada (cheat) tras la moneda del
	-- jugador. Mas corto que COMPROBAR: un credito se registra en pocos frames.
	C.CONFIRMAR = math.max(1, num('GA_CONFIRMAR', 45))          -- ~0,75 s
	C.REBOTE  = math.max(0, num('GA_ANTIRREBOTE', 8))           -- ~130 ms
	C.LIMPIAR = not apagado('GA_LIMPIAR')
	-- Gracia del barrido: hay placas (defender) que copian los creditos de su
	-- NVRAM a la RAM un pelin DESPUES de que demos el arranque por terminado.
	C.GRACIA  = math.max(0, num('GA_GRACIA', 600))              -- ~10 s
	C.CERROJO = not apagado('GA_CERROJO')
	C.TOPE    = math.max(1, num('GA_TOPE', 9))   -- casi ninguna placa clasica pasa de 9
	local tabla = os.getenv('GA_TABLA')
	C.TABLA = (tabla and tabla ~= '') and tabla or (MI_DIR .. 'creditos.dat')

	-- --- ficheros de ~/.attract (ver ficheros.lua) ---
	C.SWITCH         = ruta_attract('monedero_switch', 'GA_MONEDERO_SWITCH')
	C.CREDITOS_JUEGO = ruta_attract('creditos_juego', 'GA_CREDITOS_JUEGO')
	C.AVISO_LED      = ruta_attract('aviso_led', 'GA_AVISO_LED')
	C.PANEL_CMD      = ruta_attract('panel_cmd', 'GA_PANEL_CMD')
	C.MONEDAS_LOG    = ruta_attract('monedas.log', 'GA_MONEDAS_LOG')
	C.JUEGO_ACTUAL   = ruta_attract('juego_actual', 'GA_JUEGO_ACTUAL')
	C.BOTONES_JUEGO  = ruta_attract('botones_juego', 'GA_BOTONES_JUEGO')

	-- --- arranque.dat ---
	local TABLA_AJUSTES = AJU and AJU.leer(os.getenv('GA_AJUSTES') or (MI_DIR .. 'arranque.dat')) or nil
	if TABLA_AJUSTES then
		for _, aviso in ipairs(TABLA_AJUSTES.avisos or {}) do
			log('arranque.dat: %s', aviso)
		end
	end
	local AJUSTES = AJU and AJU.para(TABLA_AJUSTES, C.ROM, os.getenv) or nil

	local function ajuste(clave, var, defecto)
		if AJUSTES then return (AJUSTES.valor(clave, var, defecto)) end
		return num(var, defecto)
	end
	local function ajuste_cadena(clave, var, defecto)
		if AJUSTES then return (AJUSTES.cadena(clave, var, defecto)) end
		local v = os.getenv(var)
		if v and v ~= '' then return v end
		return defecto
	end
	local function ajuste_frames(clave, var, defecto)
		if AJUSTES then return (AJUSTES.frames(clave, var, defecto)) end
		return num(var, defecto)
	end
	-- Numero opcional (nil si no esta). Por la via NUMERICA: el lector guarda
	-- los valores numericos como numeros, y cadena() solo devuelve strings (un
	-- contador_x=50 del fichero era invisible, bug de 2026-11-16).
	local function ajuste_opcional(clave, var)
		if AJUSTES then
			local v = AJUSTES.valor(clave, var, nil)
			return (type(v) == 'number') and v or nil
		end
		local v = os.getenv(var)
		return v and tonumber(v) or nil
	end

	-- Arranque tapado. 'segundos' es el nombre bueno; 'arranque' es sinonimo.
	-- La duracion es EXACTA por defecto; auto=1 la alarga sola hasta detectar
	-- que la placa esta lista (necesita la direccion de creditos.dat).
	C.ARRANQUE     = math.max(0, ajuste_frames('segundos', 'GA_ARRANQUE',
		ajuste_frames('arranque', nil, 300)))
	C.ARRANQUE_MAX = math.max(0, ajuste_frames('max', 'GA_ARRANQUE_MAX', 1800))
	C.ARRANQUE_SIN = math.max(0, ajuste_frames('sin', 'GA_ARRANQUE_SIN', 900))
	C.ESTABLE      = math.max(1, ajuste_frames('estable', 'GA_ESTABLE', 120))
	C.AUTO         = ajuste('auto', 'GA_AUTO', 0) ~= 0
	-- negro=0: acelera pero SIN tapar la pantalla (para ajustar un juego).
	C.NEGRO     = ajuste('negro', 'GA_NEGRO', 1) ~= 0
	-- indicador=1: '>> CARGANDO AL 300%' mientras va acelerado (para ajustar).
	C.INDICADOR = ajuste('indicador', 'GA_INDICADOR', 0) ~= 0
	-- Velocidad durante el arranque, en %: 100 normal, 200 el doble, 0 sin freno.
	C.VELOCIDAD_PCT = math.max(0, ajuste('velocidad', 'GA_VELOCIDAD', 0))
	C.VELOCIDAD = (C.VELOCIDAD_PCT == 0) and 0 or (C.VELOCIDAD_PCT / 100.0)
	C.TURBO = (not apagado('GA_TURBO')) and (ajuste('turbo', nil, 1) ~= 0)
	-- Frameskip durante el arranque: la otra mitad del fast forward de MAME
	-- (video.cpp, effective_frameskip). MAME lo recorta a su maximo, asi que 11
	-- es "el maximo".
	C.FRAMESKIP = math.floor(ajuste('frameskip', 'GA_FRAMESKIP', 11))
	-- barrido=N (segundos): adelantar la limpieza de los creditos de la NVRAM
	-- dentro del arranque, antes de que la placa pinte su rotulo largo (Root
	-- Beer Tapper dejaba 'PRESINSERT COINAYER'). Por juego y comprobado: barrer
	-- pronto es escribir en la RAM de una placa que puede estar autoprobandose.
	C.BARRIDO_PRONTO = math.max(0, ajuste_frames('barrido', 'GA_BARRIDO', 0))
	-- nvram=0: el juego no guarda su NVRAM (los que arrancan con creditos de la
	-- sesion anterior). Pierde tambien las puntuaciones: por eso va por juego.
	C.GUARDAR_NVRAM = ajuste('nvram', nil, 1) ~= 0

	-- filtro=0: el juego lee el boton de moneda fisico tal cual, sin filtrar
	-- (mwalk ignora set_value en su COIN1: con filtro no le entraria ninguna).
	C.FILTRO = C.CERROJO and ajuste('filtro', 'GA_FILTRO', 1) ~= 0

	-- Creditos que admite la placa: al llegar se cierra el boton (la placa tira
	-- las monedas en silencio). 9 para todos (decision de Eloy 2026-11-17),
	-- limite=N por juego lo baja y limite=0 lo apaga.
	C.LIMITE = math.max(0, ajuste('limite', 'GA_LIMITE', 9))

	-- El rotulo CREDITOS N / JUEGO GRATIS. contador=0 lo esconde; contador_pos:
	-- sd=arriba dcha (def), si, id, ii, sc, ic. contador_x/contador_y, en % de
	-- pantalla, lo mueven por ejes (cada eje manda sobre su mitad de _pos).
	C.CONTADOR     = ajuste('contador', 'GA_CONTADOR', 1) ~= 0
	C.CONTADOR_POS = (ajuste_cadena('contador_pos', 'GA_CONTADOR_POS', 'sd') or 'sd'):lower()
	C.CONTADOR_X   = ajuste_opcional('contador_x', 'GA_CONTADOR_X')
	C.CONTADOR_Y   = ajuste_opcional('contador_y', 'GA_CONTADOR_Y')

	-- Free play: creditos que se mantienen por la via RAM/moneda (2: decision
	-- de Eloy) y vida a la que se pega Gauntlet (ver freeplay.lua).
	C.FREEPLAY_N    = math.max(1, ajuste('freeplay', 'GA_FREEPLAY', 2))
	C.VIDA_OBJETIVO = math.max(1, math.min(0xFFFF, ajuste('vida', 'GA_VIDA', 999)))

	return C
end
