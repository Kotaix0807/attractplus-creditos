-- Pruebas del pulsador de entradas.lua (flancos y antirrebote), sin MAME.
local M = dofile('../entradas.lua')

local fallos, pasadas = 0, 0
local function ok(titulo, cond, detalle)
	if cond then
		pasadas = pasadas + 1
		print('  ok    ' .. titulo)
	else
		fallos = fallos + 1
		print('  FALLO ' .. titulo .. '  -> ' .. tostring(detalle))
	end
end

local function igual(titulo, obtenido, esperado)
	ok(titulo, obtenido == esperado,
		string.format('esperaba <%s> y llego <%s>', tostring(esperado), tostring(obtenido)))
end


print('\n1. el pulsador cuenta flancos, no frames')
do
	local pulsado = false
	local p = M.pulsador(function() return pulsado end)

	igual('sin pulsar no cuenta', p.frame(), false)

	pulsado = true
	igual('la pulsacion se ve una vez', p.frame(), true)
	igual('mantener pulsado no repite', p.frame(), false)
	igual('ni al tercer frame', p.frame(), false)

	pulsado = false; p.frame()
	pulsado = true
	igual('soltar y volver a pulsar cuenta otra vez', p.frame(), true)
	igual('total de pulsaciones', p.veces, 2)
end


print('\n2. el pulsador tiene antirrebote')
do
	local abajo = false
	local p = M.pulsador(function() return abajo end, 8)

	-- una moneda de verdad
	abajo = true;  igual('el flanco cuenta', p.frame(), true)
	abajo = false; p.frame()

	-- rebote: los contactos vuelven a cerrar enseguida
	abajo = true;  igual('el rebote no', p.frame(), false)
	abajo = false; p.frame()
	abajo = true;  igual('ni el siguiente', p.frame(), false)
	abajo = false; p.frame()

	igual('una sola moneda contada', p.veces, 1)
	igual('y dos rebotes apuntados', p.rebotes, 2)

	-- pasado el hueco, otra moneda de verdad
	for i = 1, 10 do abajo = false; p.frame() end
	abajo = true
	igual('la siguiente moneda si', p.frame(), true)
	igual('van dos', p.veces, 2)
end

print('\n3. sin antirrebote se comporta como antes')
do
	local abajo = false
	local p = M.pulsador(function() return abajo end)

	for i = 1, 3 do
		abajo = true;  p.frame()
		abajo = false; p.frame()
	end
	igual('cuenta todos los flancos', p.veces, 3)
	igual('y no apunta rebotes', p.rebotes, 0)
end

print(string.format('\n=== pulsador: %d ok, %d fallos ===', pasadas, fallos))
os.exit(fallos == 0 and 0 or 1)
