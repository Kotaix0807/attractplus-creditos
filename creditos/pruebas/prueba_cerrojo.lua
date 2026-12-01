-- Comprobaciones del cerrojo del boton de moneda, sin MAME.
local DIR = (debug.getinfo(1, 'S').source or ''):match('^@(.*[/\\])') or ''
local CER = dofile(DIR .. '../cerrojo.lua')

local ok, fallos = 0, 0

local function comprueba(que, cond)
	if cond then ok = ok + 1; print('  ok    ' .. que)
	else fallos = fallos + 1; print('  FALLO ' .. que) end
end

-- un cerrojo de mentira que apunta lo que le piden; 'lleno' se cambia desde fuera
local function nuevo(op)
	op = op or {}
	local h = { bloqueos = 0, sueltas = 0, lleno = false, log = {} }
	local c = CER.nuevo{
		listo = op.listo,
		lleno = function() return h.lleno end,
		bloquear = function() h.bloqueos = h.bloqueos + 1 end,
		soltar   = function() h.sueltas = h.sueltas + 1 end,
		log = function(fmt, ...) h.log[#h.log + 1] = string.format(fmt, ...) end,
	}
	return c, h
end

print('\n1. con la placa lista y sitio, la moneda pasa')
do
	local c, h = nuevo()
	c.frame()
	comprueba('el boton queda abierto', c.echado == false and h.bloqueos == 0)
	comprueba('la moneda entra', c.moneda())
	comprueba('y otra', c.moneda())
	comprueba('sin motivo para cerrar', c.motivo() == nil)
end

print('\n2. mientras la placa arranca, el boton esta cerrado')
do
	local c, h = nuevo{ listo = false }
	c.frame()
	comprueba('se cierra en el primer frame', c.echado and h.bloqueos == 1)
	comprueba('el motivo es el arranque', c.motivo() == 'arrancando')
	comprueba('y la moneda se rechaza', not c.moneda())
	comprueba('se cuenta el rechazo', c.rechazadas == 1)
	comprueba('el log lo dice', h.log[1] == 'la maquina esta arrancando: boton de moneda cerrado')
	c.listo = true
	c.frame()
	comprueba('al terminar el arranque se abre', c.echado == false and h.sueltas == 1)
	comprueba('y la moneda entra', c.moneda())
end

print('\n3. la maquina llena cierra el boton, y se abre al gastar')
do
	local c, h = nuevo()
	c.frame()
	h.lleno = true
	c.frame()
	comprueba('lleno: se cierra', c.echado and h.bloqueos == 1)
	comprueba('el motivo es lleno', c.motivo() == 'lleno')
	comprueba('la moneda se rechaza', not c.moneda())
	comprueba('el log lo dice', h.log[#h.log] == 'la maquina esta llena: boton de moneda cerrado')
	local antes = h.sueltas   -- la primera decision (abierto) ya llamo a soltar
	h.lleno = false
	c.frame()
	comprueba('al gastar un credito se abre', c.echado == false and h.sueltas == antes + 1)
end

print('\n4. solo se llama a bloquear cuando cambia la situacion')
do
	local c, h = nuevo{ listo = false }
	for _ = 1, 10 do c.frame() end
	comprueba('un solo bloqueo en diez frames', h.bloqueos == 1)
	c.listo = true
	for _ = 1, 10 do c.frame() end
	comprueba('una sola suelta', h.sueltas == 1)
end

print('\n5. echado aunque el motivo ya no este: rechaza hasta el frame siguiente')
do
	-- La moneda se cuenta ANTES de c.frame(): en ese frame el cerrojo sigue
	-- echado aunque la maquina ya tenga sitio. Se rechaza; el siguiente entra.
	local c, h = nuevo()
	h.lleno = true
	c.frame()
	h.lleno = false
	comprueba('sigue echado hasta su frame', c.echado == true)
	comprueba('y la moneda de ese frame se rechaza', not c.moneda())
	comprueba('sin motivo a la vista', c.motivo() == nil)
	c.frame()
	comprueba('el frame siguiente la deja entrar', c.moneda())
end

print('\n6. sin opciones no revienta')
do
	local c = CER.nuevo()
	c.frame()
	comprueba('abierto y la moneda entra', c.moneda())
end

print(string.format('\n=== cerrojo: %d ok, %d fallos ===', ok, fallos))
os.exit(fallos == 0 and 0 or 1)
