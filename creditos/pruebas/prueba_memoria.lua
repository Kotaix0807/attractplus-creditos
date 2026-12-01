-- Pruebas del lector de creditos en memoria, sin MAME de por medio.
local M = dofile('../memoria.lua')

local fallos, pasadas = 0, 0
local function ok(t, c, d)
	if c then pasadas = pasadas + 1; print('  ok    ' .. t)
	else fallos = fallos + 1; print('  FALLO ' .. t .. '  -> ' .. tostring(d)) end
end
local function igual(t, o, e)
	ok(t, o == e, string.format('esperaba <%s> y llego <%s>', tostring(e), tostring(o)))
end

local RUTA = '/tmp/creditos_prueba.dat'

print('\n1. leer la tabla')
do
	local f = io.open(RUTA, 'w')
	f:write('# comentario que hay que ignorar\n')
	f:write('pacman @:maincpu,program,4e6e\n')
	f:write('dkong @:maincpu,program,6001\n')
	f:write('\n')
	f:close()

	local e = M.entrada(RUTA, 'pacman')
	ok('encuentra pacman', e ~= nil, 'nil')
	igual('la cpu', e.cpu, ':maincpu')
	igual('el espacio', e.espacio, 'program')
	igual('la direccion en hexadecimal', e.dir, 0x4e6e)

	igual('y el otro juego', M.entrada(RUTA, 'dkong').dir, 0x6001)
	igual('un juego que no esta', M.entrada(RUTA, 'galaga'), nil)

	-- Las lineas que vienen de la coleccion de cheats llevan marca al final
	local g = io.open(RUTA, 'a')
	g:write('galaga @:maincpu,program,9a12   # (cheat)\n')
	g:close()
	igual('lee las importadas, con marca y todo', M.entrada(RUTA, 'galaga').dir, 0x9a12)
	igual('y sabe que no esta comprobada', M.entrada(RUTA, 'galaga').comprobada, false)
	igual('las medidas si lo estan', M.entrada(RUTA, 'pacman').comprobada, true)

	-- La marca 'bcd': la placa guarda el contador en decimal codificado en
	-- binario, o sea que el byte salta de 0x09 a 0x10 y el credito 10 leido en
	-- crudo parece 16.
	local h = io.open(RUTA, 'a')
	h:write('popeye @:maincpu,program,8fdd bcd\n')
	h:write('bcdfalso @:maincpu,program,1234   # no lleva la palabra suelta\n')
	h:close()
	igual('lee la marca bcd', M.entrada(RUTA, 'popeye').bcd, true)
	igual('sin marca, no es bcd', M.entrada(RUTA, 'pacman').bcd, false)
	igual('y no se confunde con un nombre que la contenga',
		M.entrada(RUTA, 'bcdfalso').bcd, false)

	-- Hay juegos que guardan varias copias del contador y pintan desde una que
	-- no es la primera: hay que escribir en todas (Q*bert lleva tres).
	local h = io.open(RUTA, 'a')
	h:write('qbert @:maincpu,program,b60+bbd+1100\n')
	h:close()
	local q = M.entrada(RUTA, 'qbert')
	igual('lee de la primera copia', q.dir, 0xb60)
	igual('pero conoce las tres', #q.dirs, 3)
	igual('la segunda', q.dirs[2], 0xbbd)
	igual('la tercera', q.dirs[3], 0x1100)
	igual('una direccion sola tambien da lista', M.entrada(RUTA, 'pacman').dirs[1], 0x4e6e)
	igual('un fichero que no existe', M.entrada('/no/existe.dat', 'pacman'), nil)

	-- Formato de dos digitos (Namco: mappy). El contador va partido en dos
	-- bytes: la direccion principal son las UNIDADES y 'decenas=<dir>' la otra
	-- mitad. El valor es decenas*10 + unidades (lo combina creditos.lua al leer).
	local m = io.open(RUTA, 'a')
	m:write('mappy @:maincpu,program,1373 decenas=1372   # (cheat) dos digitos\n')
	m:close()
	local mp = M.entrada(RUTA, 'mappy')
	igual('la direccion principal son las unidades', mp.dir, 0x1373)
	igual('lee la direccion de las decenas', mp.decenas, 0x1372)
	igual('sin decenas=, es nil', M.entrada(RUTA, 'pacman').decenas, nil)
	igual('y una de dos digitos no es bcd', mp.bcd, false)
	igual('mappy no lleva nibble alto', mp.nibble_alto, false)

	-- Variante nibble alto (berzerk): cada digito en el nibble alto del byte.
	local bz = io.open(RUTA, 'a')
	bz:write('berzerk @:maincpu,program,8a5 decenas=8a4 nibblealto   # (cheat)\n')
	bz:close()
	local bze = M.entrada(RUTA, 'berzerk')
	igual('berzerk: unidades', bze.dir, 0x8a5)
	igual('berzerk: decenas', bze.decenas, 0x8a4)
	igual('berzerk: nibble alto', bze.nibble_alto, true)

	-- Complemento a 1 (CMOS Midway: mk/mk2/mk3). Al lado del contador va
	-- 0xFF-valor, y con 'complemento=<dir>' se escribe tambien.
	local mkf = io.open(RUTA, 'a')
	mkf:write('mk @:maincpu,:nvram/share,21c complemento=22a\n')
	mkf:close()
	local mke = M.entrada(RUTA, 'mk')
	igual('mk: contador en vivo', mke.dir, 0x21c)
	igual('mk: complemento', mke.complemento, 0x22a)
	igual('mk: sin (cheat) es comprobada', mke.comprobada, true)
	igual('sin complemento=, es nil', M.entrada(RUTA, 'pacman').complemento, nil)

	os.remove(RUTA)
end

print('\n2. el contador reparte subidas y bajadas')
do
	local valor = 0
	local c = M.contador{ leer = function() return valor end }

	c.frame()                       -- primera lectura: solo toma referencia
	igual('empieza a cero', c.dentro(), 0)

	valor = 1; c.frame()
	igual('una moneda entra', c.entrado, 1)
	igual('nada consumido', c.consumido, 0)
	igual('y hay uno dentro', c.dentro(), 1)

	valor = 3; c.frame()            -- dos creditos de golpe (tarifa 1C/2C)
	igual('sube de dos en dos tambien', c.entrado, 3)

	valor = 2; c.frame()
	igual('una partida consume uno', c.consumido, 1)

	valor = 0; c.frame()            -- partida de dos jugadores
	igual('la de dos jugadores consume dos', c.consumido, 3)
	igual('la maquina queda vacia', c.dentro(), 0)
end

print('\n3. un reset de la placa no se cobra')
do
	local valor = 9
	local c = M.contador{ leer = function() return valor end }
	c.frame()

	valor = 0; c.frame()            -- la placa se reinicia: 9 -> 0 de golpe
	igual('el salto grande se ignora', c.consumido, 0)
	ok('y queda apuntado como raro', c.raros == 1, c.raros)
end

print('\n4. si no se puede leer, no revienta')
do
	local c = M.contador{ leer = function() error('sin memoria') end }
	c.frame(); c.frame()
	igual('no cuenta nada', c.consumido, 0)

	local d = M.contador{ leer = function() return nil end }
	d.frame()
	-- nil, no 0: si no se puede leer no lo sabemos, y quien pregunta prefiere
	-- volver a su estimacion antes que creerse un cero inventado.
	igual('con nil dice que no lo sabe', d.dentro(), nil)
end

print('\n5. la placa se deja asentar antes de contar')
do
	local v = 176            -- basura de la RAM sin inicializar
	local c = M.contador{ leer = function() return v end, asentar = 3 }

	c.frame()
	igual('durante el asentamiento no se sabe', c.dentro(), nil)
	v = 4; c.frame()
	v = 0; c.frame()
	igual('y no cuenta esos cambios como consumo', c.consumido, 0)
	igual('ni como entradas', c.entrado, 0)

	c.frame()                -- aqui termina de asentarse
	igual('ya asentado, se puede preguntar', c.dentro(), 0)

	v = 2; c.frame()
	igual('y a partir de ahi cuenta bien', c.entrado, 2)
	v = 1; c.frame()
	igual('tambien lo que se lleva el juego', c.consumido, 1)
end

print('\n6. al asentarse se quitan los creditos que nadie ha pagado')
do
	local ram = 3            -- el pillo colo monedas antes de que corramos
	local limpiado = nil

	local c = M.contador{
		leer = function() return ram end,
		asentar = 1,
		al_asentar = function(n)
			limpiado = n
			ram = 0
		end,
	}

	c.frame()
	igual('todavia no', limpiado, nil)
	c.frame()
	igual('avisa de lo que encontro', limpiado, 3)
	igual('y la maquina queda a cero', c.dentro(), 0)

	-- lo importante: esa bajada de 3 a 0 es NUESTRA, no una partida jugada
	igual('la limpieza no se cuenta como consumo', c.consumido, 0)

	ram = 1; c.frame()
	igual('a partir de ahi cuenta normal', c.entrado, 1)
end

print('\n7. leer y escribir el contador en creditos, no en bytes')
do
	-- Una RAM de mentira con read_u8/write_u8, como un espacio de MAME
	local function ram(ini)
		local m = { b = ini or {} }
		function m:read_u8(d) return self.b[d] or 0 end
		function m:write_u8(d, v) self.b[d] = v end
		return m
	end

	local r = ram{ [0x10] = 7 }
	local leer, escribir = M.acceso({ dir = 0x10 }, r)
	igual('binario: se lee tal cual', leer(), 7)
	escribir(3)
	igual('y se escribe tal cual', r.b[0x10], 3)

	r = ram{ [0x10] = 0x12 }
	leer, escribir = M.acceso({ dir = 0x10, bcd = true }, r)
	igual('BCD: 0x12 son 12 creditos', leer(), 12)
	escribir(10)
	igual('y 10 se escribe 0x10', r.b[0x10], 0x10)
	r.b[0x10] = 0xB0
	igual('un nibble que no es BCD se devuelve crudo', leer(), 0xB0)
	escribir(150)
	igual('el BCD topa en 99', r.b[0x10], 0x99)

	r = ram{ [0x20] = 3, [0x21] = 1 }
	leer, escribir = M.acceso({ dir = 0x20, decenas = 0x21 }, r)
	igual('dos digitos: decenas*10 + unidades', leer(), 13)
	escribir(27)
	igual('y se reparten al escribir', r.b[0x21] * 10 + r.b[0x20], 27)

	r = ram{ [0x20] = 0x30, [0x21] = 0x10 }
	leer, escribir = M.acceso({ dir = 0x20, decenas = 0x21, nibble_alto = true }, r)
	igual('digito en el nibble alto (berzerk)', leer(), 13)

	r = ram{}
	leer, escribir = M.acceso({ dir = 0x30, dirs = { 0x30, 0x40, 0x50 } }, r)
	escribir(4)
	ok('las copias se escriben todas', r.b[0x30] == 4 and r.b[0x40] == 4 and r.b[0x50] == 4)

	r = ram{}
	leer, escribir = M.acceso({ dir = 0x60, complemento = 0x61 }, r)
	escribir(5)
	igual('el complemento a 1 se escribe al lado (mk)', r.b[0x61], 0xFA)
end

print(string.format('\n=== memoria: %d ok, %d fallos ===', pasadas, fallos))
os.exit(fallos == 0 and 0 or 1)
