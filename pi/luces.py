#!/usr/bin/env python3
# luces.py - la Raspberry Pi maneja el PCA9685 de las luces y el rele del
# monedero. Sustituye al Arduino (arduino/Arcade.ino), del que es una traduccion
# directa: mismo protocolo, mismas animaciones, misma marquesina.
#
# Por que en la Pi: el PWM de los LEDs metia barras en el CRT a traves de la
# masa del cable USB entre el Arduino y el PC de la cabina. La Pi solo toca la
# cabina por Ethernet, que aisla las masas (ver CLAUDE.md).
#
# Escucha en ESCUCHA:PUERTO (10.55.0.1:7000, el cable con la cabina). El
# demonio de la cabina, arduino/moneyBank.py, se conecta y manda las mismas
# lineas que mandaba al Arduino por el puerto serie:
#
#   M0 / M1     rele de ACEPTAR monedas (canal 15, via ULN B): 1 acepta, 0 cierra
#   R0 / R1     ALIMENTACION del monedero (canal 13): normalmente siempre ON
#   L<n>        brillo global 0..255 (escala los LEDs, no el monedero ni el rele)
#   A<n>        animacion de atraccion n (0 = apagado); 8 = show rotatorio
#   B<hex>      botones del juego: respiracion en los LEDs de la mascara de 13 bits
#   P<ch>,<v>   pinta el LED ch (0..12) a v (0..255) (minijuegos)
#   X           apaga todos los LEDs
#
# Un solo cliente a la vez: uno nuevo sustituye al anterior. Si el cliente se
# va, se cierra el rele (sin nadie que mande, la ranura no debe aceptar monedas)
# y se vuelve a la animacion de atraccion, como el Arduino al reiniciarse.
#
# Si en SILENCIO segundos no llega nada (cabina suspendida o apagada), todos los
# canales se apagan y el PCA se duerme. Al volver a oir a la cabina se despierta
# y el monedero recalibra: alimentacion de vuelta con el solenoide activo.
#
# Sin dependencias: el I2C va por ioctl sobre /dev/i2c-1 (el usuario ubuntu
# esta en dialout, dueno del dispositivo).
#
#   python3 luces.py               el servicio (luces.service)
#   python3 luces.py --self-check  prueba sin PCA: todas las animaciones y el protocolo
import fcntl
import math
import os
import random
import socket
import sys
import time

ESCUCHA = os.environ.get("ESCUCHA", "10.55.0.1")
PUERTO = int(os.environ.get("PUERTO", "7000"))
# Quien puede mandar ordenes: la cabina y la propia Pi (pruebas locales).
PERMITIDOS = set(os.environ.get("PERMITIDOS", "10.55.0.2 10.55.0.1 127.0.0.1").split())
BUS = os.environ.get("I2C_BUS", "/dev/i2c-1")
DIRECCION = 0x40
FRAME = 0.017            # ~58 fotogramas/s, el ritmo del loop del Arduino
# Sin noticias de la cabina en este rato (moneyBank.py manda un latido por
# segundo) es que esta suspendida o apagada: el PCA se apaga y se duerme.
SILENCIO = 10.0
# Recalibrar el monedero al despertar: la MISMA secuencia que el reinicio del
# monedero de moneyBank.py (rebootMoneyBank), medida por Eloy. Solenoide activo,
# alimentacion cortada CORTE_MS, alimentacion de vuelta y solenoide fuera a los
# CALIBRA_MS exactos: el monedero arranca con el solenoide activo 0,53 s. Con
# mas rato (la primera version lo dejaba 2,03 s con alimentacion) calibra mal y
# cuenta 2 monedas por cada una.
CORTE_MS = 1500
CALIBRA_MS = 2030

NUM_LEDS = 13
CANAL_MONEDERO = 13      # ALIMENTACION del monedero: on/off, sin brillo
CANAL_MARQUESINA = 14
CANAL_RELE = 15          # rele de aceptar monedas: on/off, sin brillo
SIN_BRILLO = (CANAL_MONEDERO, CANAL_RELE)

M_OFF, M_ANIM, M_BOTONES, M_PINTA = range(4)

ORDEN_ZIGZAG = [0, 1, 8, 6, 2, 7, 5, 3, 10, 12, 4, 9, 11]
GRILLA = [[1, 8, 6, 3, 10, 12], [2, 7, 5, 4, 9, 11]]
MODOS_SHOW = [1, 2, 3, 4, 5, 6, 7, 9, 10, 12, 13, 14, 15, 16, 17, 18, 19, 20,
              21, 22, 23, 24, 25, 26]


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def millis():
    return int(time.monotonic() * 1000)


def rnd(a, b):           # random(a, b) de Arduino: [a, b)
    return random.randrange(a, b)


def constrain(v, lo, hi):
    return lo if v < lo else hi if v > hi else v


def curva(x):
    return int(x * x * 4095.0)


def idxz(f, col):
    return 1 + f * 3 + col if col < 3 else 7 + f * 3 + (col - 3)


def coordenadas(i):
    if i == 0:
        return -1, -1
    j = i - 1
    return (j % 6) // 3, (j // 6) * 3 + j % 3


def perimetro(k):
    return idxz(0, k) if k < 6 else idxz(1, 11 - k)


class PCA:
    """El chip por I2C. Se escriben los 16 canales de una vez (auto-incremento),
    y solo si algo cambio desde la ultima escritura."""

    def __init__(self, bus=BUS):
        self.bus, self.fd, self.ultimo = bus, None, None

    def abrir(self):
        self.fd = os.open(self.bus, os.O_RDWR)
        fcntl.ioctl(self.fd, 0x0703, DIRECCION)          # I2C_SLAVE
        self._w(0x00, 0x10)                              # MODE1: dormir
        self._w(0xFE, 5)                                 # prescaler: 1000 Hz
        self._w(0x00, 0x20)                              # despertar, auto-incremento
        time.sleep(0.001)
        self._w(0x00, 0xA0)                              # reiniciar el PWM
        self.ultimo = None

    def dormir(self):
        """Todo apagado (monedero y rele incluidos) y el oscilador parado. Al
        volver, escribir() lo reabre con abrir(), que lo despierta."""
        if self.fd is None:
            self.abrir()
        self._w(0xFA, 0, 0, 0, 0x10)                     # ALL_LED: FULL OFF
        self._w(0x00, 0x30)                              # MODE1: dormir (con auto-incremento)
        self.cerrar()

    def _w(self, *b):
        os.write(self.fd, bytes(b))

    def escribir(self, regs):
        """regs: lista de 64 bytes (ON_L, ON_H, OFF_L, OFF_H de cada canal)."""
        if regs == self.ultimo:
            return
        if self.fd is None:
            self.abrir()
        self._w(0x06, *regs)
        self.ultimo = list(regs)

    def cerrar(self):
        if self.fd is not None:
            try:
                os.close(self.fd)
            except OSError:
                pass
        self.fd, self.ultimo = None, None


class Luces:
    """El estado y las animaciones: lo que hacia el loop() del Arduino. Cada
    fotograma calcula los 16 canales en self.canal (0..4095, ya escalados) y
    regs() los convierte a los registros del PCA."""

    def __init__(self, reloj=millis):
        self.reloj = reloj
        self.canal = [0] * 16
        self.brillo_global = 255
        self.ultimo_pintado = [0] * NUM_LEDS
        self.en_juego = False
        self.modo = M_ANIM          # arranca animando, como el Arduino
        self.anim = 8
        self.mascara = 0
        self.ultimo_cambio_show = self.reloj()
        self.sub_show = 0
        self.buf = [0] * NUM_LEDS
        self.fx = [0] * 6
        self.fx_t = 0
        self.ms = 0
        self._anterior, self._inicio = -1, 0
        self.rele = False                  # lo ultimo que pidio la cabina con M
        self.fin_calibrado = None
        self.encender_monedero = None      # durante la recalibracion: cuando vuelve la corriente
        self.fijar(CANAL_MONEDERO, 4095)   # alimentacion del monedero SIEMPRE on
        self.fijar(CANAL_RELE, 0)          # ranura cerrada hasta que manden M1

    # --- canales ---
    def fijar(self, ch, brillo):
        if ch not in SIN_BRILLO:
            brillo = brillo * self.brillo_global // 255
        self.canal[ch] = constrain(int(brillo), 0, 4095)

    def apagar_todos(self):
        for i in range(16):
            if i not in (CANAL_MONEDERO, CANAL_MARQUESINA, CANAL_RELE):
                self.canal[i] = 0

    def fijar_columna(self, col, brillo):
        if col == 0:
            self.fijar(0, brillo)
            return
        self.fijar(GRILLA[0][col - 1], brillo)
        self.fijar(GRILLA[1][col - 1], brillo)

    def regs(self):
        """Los 64 bytes del PCA. Cada canal se enciende en un punto distinto del
        ciclo (16 escalones de 256): si todos arrancan a la vez, sus picos de
        corriente se suman en un golpe que ensucia la masa (barras en el CRT)."""
        out = []
        for ch, v in enumerate(self.canal):
            if v <= 0:
                out += [0, 0, 0, 0x10]               # FULL OFF
            elif v >= 4095:
                out += [0, 0x10, 0, 0]               # FULL ON, sin PWM
            else:
                on = ch * 256
                off = (on + v) % 4096
                out += [on & 0xFF, on >> 8, off & 0xFF, off >> 8]
        return out

    # --- protocolo ---
    def cambiar_modo(self, m):
        if self.modo != m:
            self.modo = m
            self.apagar_todos()

    def linea(self, texto):
        texto = texto.strip()
        if not texto:
            return
        c, arg = texto[0], texto[1:]
        try:
            if c == "M":
                self.rele = int(arg) != 0
                if self.fin_calibrado is None:   # calibrando, el rele espera a terminar
                    self.fijar(CANAL_RELE, 4095 if self.rele else 0)
            elif c == "R":
                self.fijar(CANAL_MONEDERO, 4095 if int(arg) != 0 else 0)
            elif c == "L":
                self.brillo_global = constrain(int(arg), 0, 255)
                if self.modo == M_PINTA:   # el minijuego no repinta: re-escalar lo ultimo
                    for i in range(NUM_LEDS):
                        self.fijar(i, self.ultimo_pintado[i])
            elif c == "A":
                n = int(arg)
                self.en_juego = False
                if n <= 0:
                    self.modo = M_OFF
                    self.apagar_todos()
                else:
                    self.anim = n
                    if n == 8:
                        self.ultimo_cambio_show = self.reloj()
                    self.cambiar_modo(M_ANIM)
            elif c == "B":
                m = int(arg, 16) if arg else 0
                self.en_juego = True    # B0 tambien: un juego sin botones sigue siendo un juego
                if m == 0:
                    self.modo = M_OFF
                    self.apagar_todos()
                else:
                    self.mascara = m
                    self.cambiar_modo(M_BOTONES)
            elif c == "P":
                ch, v = arg.split(",", 1)
                ch, v = int(ch), constrain(int(v), 0, 255)
                if 0 <= ch < NUM_LEDS:
                    self.modo = M_PINTA
                    self.ultimo_pintado[ch] = v * 4095 // 255
                    self.fijar(ch, self.ultimo_pintado[ch])
            elif c == "X":
                self.apagar_todos()
                self.ultimo_pintado = [0] * NUM_LEDS
                self.modo = M_PINTA
        except ValueError:
            log("linea no entendida:", repr(texto))

    def sin_cliente(self):
        """El demonio se fue: ranura cerrada y atraccion."""
        self.rele, self.fin_calibrado = False, None
        if self.encender_monedero is not None:     # a media calibracion: corriente de vuelta
            self.encender_monedero = None
            self.fijar(CANAL_MONEDERO, 4095)
        self.fijar(CANAL_RELE, 0)
        self.linea("A8")

    def calibrar_monedero(self):
        """Tras dormir, el monedero estuvo sin alimentacion: se recalibra con la
        secuencia de Eloy (ver CORTE_MS) y luego el rele queda como lo pida M."""
        ahora = self.reloj()
        self.fijar(CANAL_MONEDERO, 0)              # sigue cortada CORTE_MS
        self.fijar(CANAL_RELE, 4095)               # solenoide activo
        self.encender_monedero = ahora + CORTE_MS
        self.fin_calibrado = ahora + CALIBRA_MS

    # --- el fotograma ---
    def frame(self):
        if self.encender_monedero is not None and self.reloj() >= self.encender_monedero:
            self.encender_monedero = None
            self.fijar(CANAL_MONEDERO, 4095)       # alimentacion de vuelta: calibra
        if self.fin_calibrado is not None and self.reloj() >= self.fin_calibrado:
            self.fin_calibrado = None
            self.fijar(CANAL_RELE, 4095 if self.rele else 0)
        if self.modo == M_ANIM:
            if self.anim == 8:
                if self.reloj() - self.ultimo_cambio_show >= 8000:
                    self.ultimo_cambio_show = self.reloj()
                    self.sub_show = (self.sub_show + 1) % len(MODOS_SHOW)
                self.ejecutar(MODOS_SHOW[self.sub_show])
            else:
                self.ejecutar(self.anim)
        elif self.modo == M_BOTONES:
            b = int(((math.sin(self.reloj() * 0.004) + 1.0) * 0.5) ** 2 * 4095.0)
            for i in range(NUM_LEDS):
                self.fijar(i, b if (self.mascara >> i) & 1 else 0)
        self.marquesina()

    def marquesina(self):
        # menu: del 15% al 100%, ~4 s; juego: del 75% al 100%, ~6 s
        s = (math.sin(self.reloj() * (0.001 if self.en_juego else 0.0015)) + 1.0) * 0.5
        suelo = 0.75 if self.en_juego else 0.15
        self.fijar(CANAL_MARQUESINA, int((suelo + (1.0 - suelo) * s * s) * 4095.0))

    def pintar_buf(self, decay):
        for i in range(NUM_LEDS):
            self.fijar(ORDEN_ZIGZAG[i], self.buf[i])
            self.buf[i] = int(self.buf[i] * decay)
            if self.buf[i] < 15:
                self.buf[i] = 0

    def ejecutar(self, m):
        if m != self._anterior:      # efecto nuevo: estado limpio
            self._anterior, self._inicio = m, self.reloj()
            self.fx_t, self.fx, self.buf = 0, [0] * 6, [0] * NUM_LEDS
        self.ms = self.reloj() - self._inicio
        efecto = ANIMACIONES.get(m)
        if efecto:
            efecto(self)

    # --- las animaciones (las de Arcade.ino, una a una) ---
    def zigzag(self):
        pos = math.fmod(self.ms * 0.010, float(NUM_LEDS))
        for i in range(NUM_LEDS):
            dist = pos - i
            if dist < 0:
                dist += NUM_LEDS
            if dist < 3.5:
                f = (3.5 - dist) / 3.5
                self.fijar(ORDEN_ZIGZAG[i], int(f * f * 4095.0))
            else:
                self.fijar(ORDEN_ZIGZAG[i], 0)

    def ola(self):
        t = self.ms * 0.004
        for i in range(NUM_LEDS):
            onda = (math.sin(t - i * 0.48) + 1.0) * 0.5
            self.fijar(ORDEN_ZIGZAG[i], int(onda * onda * 4095.0))

    def columna2d(self):
        ciclo = math.fmod(self.ms * 0.006, 12.0)
        pos = ciclo if ciclo < 6.0 else 12.0 - ciclo
        for col in range(7):
            d = abs(pos - col)
            self.fijar_columna(col, int(((1.8 - d) / 1.8) ** 2 * 4095.0) if d < 1.8 else 0)

    def versus(self):
        s = math.sin(self.ms * 0.005)
        b1 = int(((s + 1.0) * 0.5) ** 2 * 4095.0)
        b2 = int(((-s + 1.0) * 0.5) ** 2 * 4095.0)
        self.fijar(0, int((math.sin(self.ms * 0.01) + 1.0) * 2000.0))
        for i in range(1, 7):
            self.fijar(ORDEN_ZIGZAG[i], b1)
        for i in range(7, 13):
            self.fijar(ORDEN_ZIGZAG[i], b2)

    def rebote(self):
        s = math.sin(self.ms * 0.007)
        up = int(((s + 1.0) * 0.5) ** 2 * 4095.0)
        down = int(((-s + 1.0) * 0.5) ** 2 * 4095.0)
        self.fijar(0, up)
        for col in range(6):
            self.fijar(GRILLA[0][col], up)
            self.fijar(GRILLA[1][col], down)

    def estrellas(self):
        if rnd(0, 100) < 20:
            self.buf[rnd(0, NUM_LEDS)] = 4095
        self.pintar_buf(0.88)

    def respiracion(self):
        b = int(((math.sin(self.ms * 0.0025) + 1.0) * 0.5) ** 2 * 4095.0)
        for i in range(NUM_LEDS):
            self.fijar(ORDEN_ZIGZAG[i], b)

    def lluvia_neon(self):
        paso = math.fmod(self.ms * 0.007, 7.0)
        for col in range(7):
            d = abs(paso - col)
            self.fijar_columna(col, int((1.2 - d) / 1.2 * 4095.0) if d < 1.2 else 0)

    def radar(self):
        radio = math.fmod(self.ms * 0.005, 4.0)
        for i in range(NUM_LEDS):
            diff = abs(abs(i - 6.0) * 0.3 - radio)
            self.fijar(ORDEN_ZIGZAG[i], int((0.8 - diff) / 0.8 * 4095.0) if diff < 0.8 else 0)

    def latido(self):
        t = self.ms % 1200
        x = 0.0
        if t < 150:
            x = 1.0 - t / 150.0
        elif 250 <= t < 500:
            x = 0.7 * (1.0 - (t - 250) / 250.0)
        b = curva(x)
        for i in range(NUM_LEDS):
            self.fijar(ORDEN_ZIGZAG[i], b)

    def fuegos(self):
        fx = self.fx
        if self.ms - self.fx_t >= (700 if fx[1] == 2 else 120):
            self.fx_t = self.ms
            fx[1] = (fx[1] + 1) % 3
            if fx[1] == 0:
                fx[0] = rnd(0, 6)
            if fx[1] == 2:
                for c in range(fx[0] - 1, fx[0] + 2):
                    if 0 <= c <= 5:
                        self.buf[idxz(0, c)] = 4095
                        self.buf[idxz(1, c)] = 2500
                if fx[0] < 2:
                    self.buf[0] = 4095
        if fx[1] < 2:
            self.buf[idxz(1 - fx[1], fx[0])] = 1200
        self.pintar_buf(0.9)

    def ping_pong(self):
        paso = self.ms // 110
        p = paso % 10
        col = p if p < 6 else 10 - p
        f = paso % 2
        self.buf[idxz(f, col)] = 4095
        if col in (0, 5):
            self.buf[idxz(1 - f, col)] = 4095
        if col == 0:
            self.buf[0] = 2000
        self.pintar_buf(0.7)

    def sirena(self):
        t = self.ms % 800
        s = t % 400
        on = s < 360 and (s % 120) < 60
        b1 = 4095 if on and t < 400 else 0
        b2 = 4095 if on and t >= 400 else 0
        self.fijar(0, b1)
        for f in range(2):
            for col in range(6):
                self.fijar(GRILLA[f][col], b1 if col < 3 else b2)

    def ruleta(self):
        fx = self.fx
        if fx[1] == 0:
            fx[1] = 25
        if fx[2] == 0:
            if self.ms - self.fx_t >= fx[1]:
                self.fx_t = self.ms
                fx[0] = (fx[0] + 1) % 12
                fx[1] += fx[1] // 10 + rnd(1, 4)
                if fx[1] > 380:
                    fx[2] = 1
            self.buf[perimetro(fx[0])] = 4095
        else:
            b = 0 if ((self.ms - self.fx_t) // 120) % 2 else 4095
            self.buf[perimetro(fx[0])] = b
            self.buf[0] = b
            if self.ms - self.fx_t >= 2000:
                fx[1], fx[2] = 25, 0
        self.pintar_buf(0.8)

    def llenado(self):
        t = self.ms % 3600
        if t < 1950:
            n = t // 150
        elif t < 2550:
            n = 0 if ((t - 1950) // 100) % 2 else NUM_LEDS
        else:
            n = max(0, 13 - (t - 2550) // 80)
        for i in range(NUM_LEDS):
            b = 4095 if i < n else 0
            if t < 1950 and i == n:
                b = 500
            self.fijar(ORDEN_ZIGZAG[i], b)

    def tormenta(self):
        fx = self.fx
        if fx[0] == 0 and rnd(0, 180) == 0:
            fx[0] = rnd(2, 5)
        if fx[0] > 0 and rnd(0, 5) == 0:
            self.buf = [4095] * NUM_LEDS
            fx[0] -= 1
        for i in range(NUM_LEDS):
            if self.buf[i] < 120:
                self.buf[i] = rnd(20, 120)
        self.pintar_buf(0.75)

    def fuego(self):
        for i in range(NUM_LEDS):
            f, _ = coordenadas(i)
            minimo = 1800 if f == 1 else 300
            self.buf[i] = constrain(self.buf[i] + rnd(-500, 501), minimo, 4095)
            self.fijar(ORDEN_ZIGZAG[i], self.buf[i])

    def binario(self):
        n = self.ms // 200
        for i in range(1, NUM_LEDS):
            self.fijar(ORDEN_ZIGZAG[i], 4095 if (n >> (i - 1)) & 1 else 0)
        self.fijar(0, 1500 if self.ms % 200 < 40 else 0)

    def cortina(self):
        c = self.ms % 2400
        r = c / 300.0 if c < 1200 else (2400 - c) / 300.0
        for i in range(NUM_LEDS):
            _, col = coordenadas(i)
            self.fijar(ORDEN_ZIGZAG[i], curva(constrain(r - abs(col - 2.5), 0.0, 1.0)))

    def ajedrez(self):
        fase = (self.ms // 350) % 2
        for i in range(NUM_LEDS):
            f, col = coordenadas(i)
            self.fijar(ORDEN_ZIGZAG[i], 4095 if (f + col + 2) % 2 == fase else 0)

    def gotas(self):
        fx = self.fx
        for col in range(6):
            if fx[col] == 0 and rnd(0, 50) == 0:
                fx[col] = 1
            if fx[col] == 0:
                continue
            if fx[col] == 1:
                self.buf[idxz(0, col)] = 4095
            if fx[col] == 8:
                self.buf[idxz(1, col)] = 4095
            fx[col] += 1
            if fx[col] > 8:
                fx[col] = 0
        self.buf[0] = 400
        self.pintar_buf(0.85)

    def cometas(self):
        p = (self.ms // 90) % 9
        if p < 6:
            self.buf[idxz(0, p)] = 4095
            self.buf[idxz(1, 5 - p)] = 4095
        if p in (2, 3):
            self.buf[0] = 4095
        self.pintar_buf(0.8)

    def disco(self):
        t = self.ms * 0.001
        for i in range(NUM_LEDS):
            s = math.sin(t * (2 + i % 5) + i * 1.7)
            self.fijar(ORDEN_ZIGZAG[i], curva((s + 1.0) * 0.5))

    def onda_impacto(self):
        fx = self.fx
        t = self.ms - self.fx_t
        if t >= 1300:
            self.fx_t = self.ms
            fx[0], fx[1] = rnd(0, 2), rnd(0, 6)
            t = 0
        r = t / 180.0
        for i in range(NUM_LEDS):
            f, col = coordenadas(i)
            d = abs(f - fx[0]) + abs(col - fx[1])
            self.fijar(ORDEN_ZIGZAG[i], curva(constrain(1.0 - abs(d - r), 0.0, 1.0)))


ANIMACIONES = {
    1: Luces.zigzag, 2: Luces.ola, 3: Luces.columna2d, 4: Luces.versus,
    5: Luces.rebote, 6: Luces.estrellas, 7: Luces.respiracion, 9: Luces.lluvia_neon,
    10: Luces.radar, 12: Luces.latido, 13: Luces.fuegos, 14: Luces.ping_pong,
    15: Luces.sirena, 16: Luces.ruleta, 17: Luces.llenado, 18: Luces.tormenta,
    19: Luces.fuego, 20: Luces.binario, 21: Luces.cortina, 22: Luces.ajedrez,
    23: Luces.gotas, 24: Luces.cometas, 25: Luces.disco, 26: Luces.onda_impacto,
}


def servir():
    pca, luces = PCA(), Luces()
    srv = None
    cliente, buf = None, b""
    ultimo_dato, dormida = time.monotonic(), False
    while True:
        inicio = time.monotonic()

        # El servidor se (re)crea hasta que la IP exista: al arrancar la Pi el
        # cable puede tardar, y sin esto el servicio fallaria en bucle.
        if srv is None:
            try:
                srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                srv.bind((ESCUCHA, PUERTO))
                srv.listen(1)
                srv.setblocking(False)
                log("escuchando en %s:%d" % (ESCUCHA, PUERTO))
            except OSError as e:
                log("no puedo escuchar en %s:%d (%s), reintento" % (ESCUCHA, PUERTO, e))
                srv.close()
                srv = None

        if srv is not None:
            try:
                nuevo, de = srv.accept()
                # Solo la cabina (y la propia Pi, para probar). Linux acepta
                # paquetes a 10.55.0.1 por CUALQUIER interfaz: sin esto, un equipo
                # del wifi con una ruta a mano podria abrir la ranura.
                if de[0] not in PERMITIDOS:
                    nuevo.close()
                    log("rechazo una conexion de %s:%d" % de)
                    raise BlockingIOError
                if cliente is not None:
                    cliente.close()
                    log("cliente sustituido")
                cliente, buf = nuevo, b""
                cliente.setblocking(False)
                log("cliente conectado desde %s:%d" % de)
            except BlockingIOError:
                pass

        if cliente is not None:
            cerrado = False
            try:
                datos = cliente.recv(4096)
                if datos:
                    buf += datos
                    ultimo_dato = inicio
                else:
                    cerrado = True
            except BlockingIOError:
                pass
            except OSError:
                cerrado = True
            while b"\n" in buf or b"\r" in buf:
                partes = buf.replace(b"\r", b"\n").split(b"\n", 1)
                luces.linea(partes[0].decode("ascii", "replace"))
                buf = partes[1]
            if len(buf) > 256:      # basura sin salto de linea
                buf = b""
            if cerrado:
                cliente.close()
                cliente = None
                luces.sin_cliente()
                log("cliente desconectado: rele cerrado, vuelvo a la atraccion")

        callada = inicio - ultimo_dato > SILENCIO
        if callada and not dormida:
            try:
                pca.dormir()
                dormida = True
                log("%d s sin noticias de la cabina: PCA apagado y dormido" % SILENCIO)
            except OSError as e:
                log("error de I2C al dormir (%s), reintento" % e)
                pca.cerrar()
        elif not callada and dormida:
            dormida = False
            luces.calibrar_monedero()
            log("la cabina volvio: PCA despierto, recalibro el monedero")
        if dormida:
            time.sleep(FRAME)
            continue

        luces.frame()
        try:
            pca.escribir(luces.regs())
        except OSError as e:
            log("error de I2C (%s), reintento" % e)
            pca.cerrar()
            time.sleep(1)

        resto = FRAME - (time.monotonic() - inicio)
        if resto > 0:
            time.sleep(resto)


def self_check():
    """Sin PCA: todas las animaciones un rato, el protocolo y los registros."""
    t = [0]
    l = Luces(reloj=lambda: t[0])

    def avanzar(ms, pasos):
        for _ in range(pasos):
            t[0] += ms
            l.frame()
            assert all(0 <= v <= 4095 for v in l.canal), l.canal
            r = l.regs()
            assert len(r) == 64 and all(0 <= b <= 255 for b in r)

    for n in [0] + list(ANIMACIONES) + [8]:
        l.linea("A%d" % n)
        avanzar(17, 600)                       # ~10 s de cada una
    l.linea("A8")
    avanzar(17, 60 * 60 * 3)                   # el show rota por todas en 3 min
    assert l.sub_show != 0 or len(MODOS_SHOW) == 1

    l.linea("M1")
    assert l.canal[CANAL_RELE] == 4095 and l.regs()[CANAL_RELE * 4 + 1] == 0x10
    l.linea("L0")
    assert l.canal[CANAL_RELE] == 4095, "el brillo no puede apagar el rele"
    assert l.canal[CANAL_MONEDERO] == 4095
    l.linea("M0")
    assert l.canal[CANAL_RELE] == 0 and l.regs()[CANAL_RELE * 4 + 3] == 0x10
    l.linea("L255")

    l.linea("B5")                              # LEDs 0 y 2
    avanzar(17, 100)
    assert l.modo == M_BOTONES and l.en_juego
    assert all(l.canal[i] == 0 for i in range(NUM_LEDS) if i not in (0, 2))

    l.linea("X")
    l.linea("P3,255")
    assert l.modo == M_PINTA and l.canal[3] == 4095
    l.linea("L128")
    assert l.canal[3] == 4095 * 128 // 255, "re-escala lo pintado"
    l.linea("basura")
    l.linea("P99,10")
    l.linea("Bzz")

    l.linea("M1")
    l.sin_cliente()
    assert l.canal[CANAL_RELE] == 0 and l.modo == M_ANIM and l.anim == 8

    # despertar: la secuencia de Eloy. Solenoide activo y corriente cortada
    # CORTE_MS; corriente de vuelta; solenoide fuera a los CALIBRA_MS.
    l.canal[CANAL_MONEDERO] = 0
    l.calibrar_monedero()
    assert l.canal[CANAL_MONEDERO] == 0 and l.canal[CANAL_RELE] == 4095
    l.linea("M1")
    l.linea("M0")                              # llega mientras calibra: espera
    avanzar(17, CORTE_MS // 17 - 2)
    assert l.canal[CANAL_MONEDERO] == 0, "la corriente volvio antes del corte"
    avanzar(17, 4)
    assert l.canal[CANAL_MONEDERO] == 4095, "la corriente no volvio tras el corte"
    assert l.canal[CANAL_RELE] == 4095, "el solenoide tiene que seguir activo al volver la corriente"
    avanzar(17, (CALIBRA_MS - CORTE_MS) // 17 - 6)
    assert l.canal[CANAL_RELE] == 4095, "el solenoide se apago antes de tiempo"
    avanzar(17, 6)                             # ya pasados los CALIBRA_MS
    assert l.canal[CANAL_RELE] == 0, "tras calibrar debe quedar como pidio M (M0)"
    l.linea("M1")
    assert l.canal[CANAL_RELE] == 4095
    l.calibrar_monedero()
    avanzar(17, CALIBRA_MS // 17 + 2)
    assert l.canal[CANAL_RELE] == 4095, "con M1 el rele sigue abierto tras calibrar"
    l.linea("M0")

    l.canal = [0] * 16
    l.canal[2] = 100
    r = l.regs()
    assert r[8:12] == [0, 2, 100, 2], r[8:12]  # desfase: canal 2 empieza en 512
    print("luces.py self-check OK")


if __name__ == "__main__":
    if "--self-check" in sys.argv:
        self_check()
    else:
        log("luces.py arrancando (PCA 0x%02x en %s)" % (DIRECCION, BUS))
        servir()
