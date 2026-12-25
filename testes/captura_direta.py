"""Captura de verdade (simba-portal + PipeWire no compositor invisível): direto da placa e o caminho comum.
Confere as cores do vídeo decodificado, duas pessoas entrando e saindo, e quanto de CPU gasta."""
import os, socket, subprocess, sys, threading, time
C = os.path.expanduser("~/Work/simba-compositor/testes")
if len(sys.argv) < 2 or sys.argv[1] == "so":
    sys.path.insert(0, C)
    from ambiente import Simba
    from compartilhar import Portal, liso, mexer
    # placa: direto; memória: portal sem placa; quebra: o portal oferece, mas a placa falha na hora
    def um(modo):
        s = Simba()
        try:
            p = Portal(s, "screen:TESTE-1", modo == "memoria"); mexer(s); liso(s, "a", "c03060"); s.d('janelas.lado(nil, "esquerda")'); time.sleep(.6)
            nos = [str(p.abrir()[0]) for _ in range(2 if modo == "quebra" else 1)]
            r = subprocess.run([sys.executable, __file__, modo, *nos], env={**s.env, **p.env}, capture_output=True, text=True, timeout=60)
            return modo, r.returncode, r.stdout + (r.stderr[-3000:] if r.returncode else "")
        finally: s.fechar()
    ruim = 0
    for m in sys.argv[2:] or ("placa", "memoria", "quebra"):
        n, c, t = um(m); print(n + ":\n" + t, end="", flush=True); ruim |= c
    sys.exit(ruim)

import logging, resource
logging.basicConfig(level=logging.INFO, stream=sys.stdout, format="   %(message)s")
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../pc"))
from simba_remoto import captura
import av
from gi.repository import GLib
captura._pixels_monitor = lambda *a: (1366, 768)

modo, nos = sys.argv[1], [int(x) for x in sys.argv[2:]]
if modo == "quebra": captura.NA_PLACA = captura.NA_PLACA.replace("0000002", "0000001")      # disposição que ninguém oferece
if modo == "quebra": captura.direto_da_placa = lambda: True
class Daqui(captura.Captura):
    def _iniciar_portal(self):
        self.tamanho, self.sessao, self.ladrilho = (1366, 768), "/", modo != "memoria"
        self.con = type("Nada", (), {"call_sync": lambda *a: None})()
        k = socket.socket(socket.AF_UNIX); k.connect(os.environ["PIPEWIRE_RUNTIME_DIR"] + "/pipewire-0"); return k.detach(), nos.pop(0)

COR = (176, 29, 93)      # c03060 convertida em BT.709 e lida como BT.601: igual nos dois caminhos
brutos = []
c = Daqui(lambda d, w, h: brutos.append((d, w, h))); c.iniciar()
assert c.direto == (modo == "placa"), "caminho errado"
def pessoa():
    q = []; return q, c.ramal(lambda d, k: q.append((d, k)), 8e6)
def ver(q):
    d = av.CodecContext.create("h264", "r"); f = None
    i = next(i for i, (_, k) in enumerate(q) if k)
    for x, _ in q[i:]:
        for f in d.decode(av.Packet(x)): pass
    return f.to_ndarray(format="rgb24")
def fim(e):
    if e: import traceback; traceback.print_exception(e)
    sys.stdout.flush(); sys.stderr.flush(); os._exit(bool(e))        # as linhas do GStreamer não deixam o Python sair sozinho
sys.excepthook = lambda t, e, b: fim(e)
a, ra = pessoa(); time.sleep(1.5)
u = lambda: sum(resource.getrusage(resource.RUSAGE_SELF)[:2])
n, t, x = len(a), time.time(), u(); time.sleep(5); dt = time.time() - t
print(f"   {(len(a)-n)/dt:.0f} quadros/s, {(u()-x)/dt*100:.0f}% de um núcleo"); assert len(a) - n > 40
img = ver(a); cor = img[400, 400]; assert img.shape == (768, 1366, 3) and all(abs(int(p) - q) < 14 for p, q in zip(cor, COR)), (img.shape, cor)
b, rb = pessoa(); time.sleep(1); n = len(a); time.sleep(1); assert b and len(a) > n, "a 2ª pessoa parou a 1ª"
assert all(abs(int(p) - q) < 14 for p, q in zip(ver(b)[400, 400], COR))
ra.fechar(); time.sleep(.5); n = len(b); time.sleep(1); assert len(b) > n, "a saída da 1ª parou a 2ª"
c.bruto(True); time.sleep(1); assert brutos, "sem quadros para quem não aceita H.264"
d, w, h = brutos[-1]; y = d[400 * w + 400]; assert len(d) == w * h * 3 // 2 and 70 < y < 115, y
assert c.viva(); c.parar(); time.sleep(.5)
print("   certo:", "direto da placa" if c.direto else "caminho comum"); fim(None)
