"""A janela de verdade no compositor invisível: baixa a versão nova, mostra o aviso, reinicia nela pelo botão. Uso: janela_linux.py <foto.png>"""
import hashlib, http.server, json, os, shutil, socketserver, subprocess, sys, tempfile, threading, time, zipfile
from pathlib import Path
sys.path.insert(0, os.path.expanduser("~/Work/simba-compositor/testes")); from ambiente import Simba
RAIZ = Path(__file__).resolve().parent.parent; CHAVE = Path.home() / ".local/share/simba-remoto-chave/privada.pem"
d = Path(tempfile.mkdtemp(prefix="sr-janela-")); web = d / "web"; (web / "latest/download").mkdir(parents=True); (web / "download").mkdir()
with zipfile.ZipFile(web / "download/p.zip", "w") as z:
    for f in (RAIZ / "pc/simba_remoto").iterdir():
        if f.is_file(): z.writestr("simba_remoto/" + f.name, f.read_bytes().replace(b'VERSAO = "1.17', b'VERSAO = "9.17') if f.name == "versao.py" else f.read_bytes())
r = json.dumps({"versao": "9.17.0", "linux": {"caminho": "p.zip", "sha256": hashlib.sha256((web / "download/p.zip").read_bytes()).hexdigest(), "base": "1.17.0"}})
j = web / "latest/download/atualizacao.json"; j.write_text(r); subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", CHAVE, "-in", j, "-out", str(j) + ".sig"], check=True)
class S(http.server.SimpleHTTPRequestHandler):
    def __init__(s, *a): super().__init__(*a, directory=str(web))
    def log_message(s, *a): pass
h = socketserver.ThreadingTCPServer(("127.0.0.1", 0), S); h.daemon_threads = True; threading.Thread(target=h.serve_forever, daemon=True).start()
sis = d / "sistema"; shutil.copytree(RAIZ / "pc/simba_remoto", sis / "simba_remoto"); (sis / "vendor").symlink_to("/usr/lib/simba-remoto/vendor"); (sis / "versao").write_text("1.17.0")
(d / "bin").mkdir(); (d / "bin/simba-remoto").symlink_to(RAIZ / "linux/simba-remoto")
amb = dict(HOME=str(d), XDG_CONFIG_HOME=str(d / "c"), XDG_DATA_HOME=str(d / "d"), XDG_STATE_HOME=str(d / "s"), SIMBA_REMOTO_SISTEMA=str(sis), SIMBA_REMOTO_ATUALIZACOES=f"http://127.0.0.1:{h.server_address[1]}/", SIMBA_REMOTO_ESPERA="2", PATH=f"{d}/bin:" + os.environ["PATH"])
def roda(): return [l for l in subprocess.run(["ps", "-eo", "pid,args"], capture_output=True, text=True).stdout.split("\n") if "-m simba_remoto" in l and "bandeja" not in l and amb["HOME"] in open(f"/proc/{l.split()[0]}/environ").read()]
def de_onde(): return [open(f"/proc/{l.split()[0]}/environ").read().split("PYTHONPATH=")[1].split("\0")[0] for l in roda()]
s = Simba(tamanho="1366x768", binario="/usr/bin/simba-compositor")
try:
    s.abrir("dbus-run-session", "--", "simba-remoto", env=amb); fim = time.time() + 25
    while not (d / "d/simba-remoto/atual").exists(): assert time.time() < fim, "não baixou"; time.sleep(.3)
    time.sleep(2.5); s.foto(sys.argv[1]); print("baixou", de_onde()); x, y = map(int, os.environ.get("BOTAO", "1210,85").split(","))
    s.mover(x, y); time.sleep(.2); s.clicar(x, y); time.sleep(6); v = de_onde(); s.foto(sys.argv[1].replace(".png", "-2.png")); print("depois", v)
    assert v and "versoes/9.17.0" in v[0]; assert not (d / "d/simba-remoto/abrindo").exists(), "sobrou a marca"; print("ok")
finally:
    for l in roda(): os.kill(int(l.split()[0]), 15)
    s.fechar(); time.sleep(.5); shutil.rmtree(d, True)
