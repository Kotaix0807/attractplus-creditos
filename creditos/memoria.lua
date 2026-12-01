-- memoria.lua - leer los creditos directamente de la RAM del juego.
--
-- Con la direccion buena (la que encuentra buscar_creditos.lua y se apunta en
-- creditos.dat) se acaban las estimaciones: se sabe exactamente cuantos
-- creditos tiene la maquina en cada momento, cuantos entran y cuantos se lleva
-- el juego. Es la misma idea que el hiscore.dat de MAME.
--
-- Sin entrada en la tabla, creditos.lua sigue estimando por pulsaciones de
-- START, que es lo que habia antes.
--
-- Aqui no se habla con MAME: se recibe una funcion para leer el byte, asi que
-- la contabilidad se prueba con lua a secas.

local M = {}

-- Busca el juego en creditos.dat. Formato de cada linea:
--   pacman @:maincpu,program,4e6e             <- comprobada ejecutando el juego
--   qbert  @:maincpu,program,b60+bbd+1100     <- el juego guarda tres copias
--   galaga @:maincpu,program,9a12 # (cheat)   <- importada, sin comprobar
--
-- Lo de las varias direcciones no es un capricho: Q*bert lleva tres copias del
-- contador y pinta desde una que no es la primera, asi que escribir en una sola
-- no se ve en pantalla. Se leen de la primera y se escriben todas.
function M.entrada(ruta, juego)
	local f = io.open(ruta, 'r')
	if not f then return nil end

	local encontrada = nil

	for linea in f:lines() do
		if not linea:match('^%s*#') then
			local nombre, cpu, espacio, dirs =
				linea:match('^%s*([%w_%-]+)%s+@([^,]+),([^,]+),([%x+]+)')
			if nombre and (nombre == juego) then
				local lista = {}
				for d in dirs:gmatch('%x+') do
					lista[#lista + 1] = tonumber(d, 16)
				end

				-- Los flags van despues de la direccion; se leen del tramo
				-- ANTES del comentario, para que un '#' con prosa no cuele.
				local sin_com = linea:gsub('#.*', '')
				local dec = sin_com:match('%f[%w]decenas=(%x+)')
				local comp = sin_com:match('%f[%w]complemento=(%x+)')

				encontrada = {
					cpu = cpu,
					espacio = espacio,
					dir = lista[1],
					dirs = lista,
					-- Las importadas de la coleccion de cheats no se han
					-- comprobado nunca: hay cheats de creditos infinitos que
					-- parchean el codigo en vez de escribir el contador.
					comprobada = not linea:find('(cheat)', 1, true),
					-- Muchas placas guardan el contador en BCD: el byte va
					-- 0x09 -> 0x10, o sea que leido en crudo el credito 10
					-- parece 16. Medido en la cabina metiendo 30 monedas en
					-- pacman, dkong, frogger y los Williams. Se marca con la
					-- palabra 'bcd' al final de la linea.
					bcd = sin_com:find('%f[%w]bcd%f[%W]') ~= nil,   -- sin el comentario: un '# no es bcd' no cuenta
					-- Algunos Namco (mappy) NO guardan el contador como un
					-- numero binario ni en BCD, sino partido en DOS bytes: uno
					-- con el digito de las decenas y otro con el de las unidades
					-- (0-9 cada uno). Con 'decenas=<dir>' al final de la linea,
					-- la direccion principal son las UNIDADES y el valor es
					-- decenas*10 + unidades. Verificado en la cabina 2026-09-16
					-- (1372=decenas, 1373=unidades: 02 04 = 24 creditos).
					decenas = dec and tonumber(dec, 16) or nil,
					-- Variante del formato de dos digitos: algunas placas guardan
					-- cada digito en el NIBBLE ALTO del byte (berzerk: la unidad va
					-- 0x10,0x20..0x90, o sea digito = byte>>4). Con la palabra
					-- 'nibblealto' al final, cada byte se lee con >>4. Verificado
					-- en berzerk 2026-09-16 (8a4=decenas, 8a5=unidades en nibble alto).
					nibble_alto = sin_com:find('%f[%w]nibblealto%f[%W]') ~= nil,
					-- Algunas CMOS (Midway: mk/mk2/mk3) guardan el contador con su
					-- COMPLEMENTO A 1 al lado (valor + complemento = 0xFF), y lo
					-- reparan/validan al arrancar. Con 'complemento=<dir>' al escribir
					-- el contador se escribe tambien 0xFF-valor ahi, para que la CMOS
					-- quede consistente y el barrido pueda resetear los creditos sin
					-- dejarla en "CMOS INVALID". Verificado en la cabina 2026-09-20.
					complemento = comp and tonumber(comp, 16) or nil,
				}
				break
			end
		end
	end

	f:close()
	return encontrada
end

-- Contador basado en la memoria del juego.
--
-- Mira como cambia el byte de los creditos y reparte los cambios: lo que sube
-- es que han entrado creditos, lo que baja es que el juego se los ha llevado.
--
-- Los saltos grandes se ignoran a proposito: un reset de la placa pone el
-- contador a cero de golpe, y eso no es una partida que haya que cobrar.
function M.contador(op)
	op = op or {}

	local c = {
		leer      = op.leer,
		max_salto = math.max(1, math.floor(op.max_salto or 4)),
		anterior  = nil,
		entrado   = 0,
		consumido = 0,
		raros     = 0,
		-- Frames que se deja asentar la placa antes de empezar a contar. Con
		-- el script arrancando en el frame 0 (que es lo que cierra la ventana
		-- de creditos gratis), la RAM del juego todavia es basura: sin esto,
		-- el primer valor leido seria cualquier cosa.
		espera    = math.max(0, math.floor(op.asentar or 0)),
		asentado  = false,
		al_asentar = op.al_asentar,
		log       = op.log or function() end,
	}

	function c.frame()
		local ok, v = pcall(c.leer)
		if not ok or type(v) ~= 'number' then return end

		if not c.asentado then
			c.anterior = v

			if c.espera > 0 then
				c.espera = c.espera - 1
				return
			end

			c.asentado = true
			if c.al_asentar then c.al_asentar(v) end

			-- al_asentar puede haber tocado la RAM (quitar creditos que nadie
			-- ha pagado): se relee para no contar ese cambio como consumo.
			local ok2, v2 = pcall(c.leer)
			if ok2 and type(v2) == 'number' then c.anterior = v2 end
			return
		end

		local d = v - c.anterior
		c.anterior = v

		if d == 0 then
			return
		elseif (d > 0) and (d <= c.max_salto) then
			c.entrado = c.entrado + d
		elseif (d < 0) and (-d <= c.max_salto) then
			c.consumido = c.consumido - d
			c.log('el juego se lleva %d credito%s (contador en %d)',
				-d, (d == -1) and '' or 's', v)
		else
			c.raros = c.raros + 1
			c.log('salto raro en el contador de creditos (%+d), lo ignoro', d)
		end
	end

	-- Fuerza el final del asentamiento. La usa quien sabe mejor que este modulo
	-- cuando la placa esta lista de verdad: el fin del arranque tapado. El
	-- contador de frames de op.asentar se queda como red por si eso no llega.
	function c.asentar_ya()
		if c.asentado then return end
		c.espera = 0
		c.frame()
	end

	-- Cuantos creditos tiene la maquina ahora mismo, o nil si todavia no se
	-- puede saber. Devolver nil es importante: mientras la placa arranca, ese
	-- byte es basura, y quien pregunta (el cuadro de aviso) prefiere volver a
	-- su estimacion antes que anunciar "DEJAS 176 CREDITOS DENTRO".
	function c.dentro()
		if not c.asentado then return nil end
		return c.anterior or 0
	end

	return c
end

-- Donde vive el contador en esta maquina. El "espacio" de creditos.dat no
-- siempre es de la CPU: puede ser un SHARE, escrito "<nombre>/share" como en
-- hiscore.dat. Missile Command lo necesita: su mapa entero es un trampolin y
-- leer por la CPU pasa por trampoline_r, que llama a load_madsel() y puede
-- corromper su video (usa la MISMA memoria para variables y bitmap).
-- Devuelve el espacio, o nil si no existe. Necesita MAME.
function M.espacio(entrada)
	local nombre, clase = entrada.espacio:match('([^/]*)/?([^/]*)')
	if clase == 'share' then
		return manager.machine.memory.shares[nombre]
	end
	local dev = manager.machine.devices[entrada.cpu]
	return dev and dev.spaces[entrada.espacio]
end

-- Leer y escribir el contador en CREDITOS, no en bytes. Es el unico sitio por
-- el que pasan todos (marcador, aviso, barrido, tope), asi que las rarezas de
-- cada placa se traducen aqui:
--   bcd          el byte va en decimal codificado: 0x10 es el credito 10.
--                Un nibble > 9 no es BCD: la RAM aun no esta asentada, se
--                devuelve el byte tal cual y que el asentamiento haga lo suyo.
--   decenas      contador partido en dos bytes, cada uno 0-9 (Namco: mappy);
--                con nibble_alto el digito va en el nibble alto (berzerk).
--   dirs         varias copias: se lee la primera y se escriben todas.
--   complemento  CMOS Midway (mk): al lado va el complemento a 1, se escribe
--                tambien o la placa lo veria descuadrado.
-- 'esp' es cualquier cosa con read_u8/write_u8, asi que se prueba sin MAME.
function M.acceso(entrada, esp)
	local function a_credito(b)
		if not entrada.bcd then return b end
		local alto, bajo = b // 16, b % 16
		if (alto > 9) or (bajo > 9) then return b end
		return (alto * 10) + bajo
	end

	local function a_byte(n)
		if not entrada.bcd then return n end
		n = math.max(0, math.min(99, n))
		return ((n // 10) * 16) + (n % 10)
	end

	local function leer()
		if entrada.decenas then
			local ub = esp:read_u8(entrada.dir)
			local tb = esp:read_u8(entrada.decenas)
			local u, t = ub, tb
			if entrada.nibble_alto then u, t = ub // 16, tb // 16 end
			if (u > 9) or (t > 9) then return ub end
			return (t * 10) + u
		end
		return a_credito(esp:read_u8(entrada.dir))
	end

	local function escribir(v)
		if entrada.decenas then
			v = math.max(0, math.min(99, v))
			local t, u = v // 10, v % 10
			if entrada.nibble_alto then t, u = t * 16, u * 16 end
			esp:write_u8(entrada.decenas, t)
			esp:write_u8(entrada.dir, u)
			return
		end
		local b = a_byte(v)
		for _, d in ipairs(entrada.dirs or { entrada.dir }) do
			esp:write_u8(d, b)
		end
		if entrada.complemento then
			esp:write_u8(entrada.complemento, (0xFF - b) % 256)
		end
	end

	return leer, escribir
end

return M
