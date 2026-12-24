"""Atualização sem rede nem conta: um servidor local faz o papel do GitHub, com resumo assinado de verdade.
Confere assinatura e soma, instalação da versão nova, escolha do lançador e volta à do sistema se ela quebrar."""
import hashlib, http.server, io, json, os, shutil, subprocess, sys, tempfile, threading, time, zipfile
from pathlib import Path
RAIZ = Path(__file__).resolve().parent.parent
CHAVE = os.environ.get("SIMBA_REMOTO_CHAVE", str(Path.home() / ".local/share/simba-remoto-chave/privada.pem"))
d = Path(tempfile.mkdtemp(prefix="sr-atualiza-")); web = d / "web"; (web / "latest/download").mkdir(parents=True); (web / "download/v9.0.0").mkdir(parents=True)
class S(http.server.SimpleHTTPRequestHandler):
    def __init__(s, *a): super().__init__(*a, directory=str(web))
    def log_message(s, *a): pass
class H(http.server.ThreadingHTTPServer):
    def server_bind(s): import socketserver; socketserver.TCPServer.server_bind(s); s.server_name, s.server_port = "local", s.server_address[1]
h = H(("127.0.0.1", 0), S); threading.Thread(target=h.serve_forever, daemon=True).start()
sistema = d / "sistema"; shutil.copytree(RAIZ / "pc/simba_remoto", sistema / "simba_remoto", ignore=shutil.ignore_patterns("__pycache__")); (sistema / "versao").write_text("1.17.0")
os.environ.update(SIMBA_REMOTO_ATUALIZACOES=f"http://127.0.0.1:{h.server_port}/", SIMBA_REMOTO_SISTEMA=str(sistema), XDG_DATA_HOME=str(d / "dados"), PYTHONDONTWRITEBYTECODE="1")
sys.path.insert(0, str(sistema)); from simba_remoto import atualizar as A
def publicar(versao="9.0.0", estraga=None, base="1.17.0", principal="import os, simba_remoto; print('nova', os.environ['PYTHONPATH'])"):
    z = io.BytesIO()
    with zipfile.ZipFile(z, "w") as f: f.writestr("simba_remoto/__init__.py", ""); f.writestr("simba_remoto/__main__.py", principal)
    z = z.getvalue(); r = json.dumps({"versao": versao, "linux": {"caminho": "v9.0.0/p.zip", "sha256": hashlib.sha256(z).hexdigest(), "base": base}}).encode()
    a = d / "r.json"; a.write_bytes(r); subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", CHAVE, "-in", a, "-out", d / "r.sig"], check=True); s = (d / "r.sig").read_bytes()
    if estraga == "resumo": r = r.replace(b"9.0.0", b"9.9.9", 1)
    if estraga == "arquivo": z += b"x"
    (web / "latest/download/atualizacao.json").write_bytes(r); (web / "latest/download/atualizacao.json.sig").write_bytes(s); (web / "download/v9.0.0/p.zip").write_bytes(z)
falhas = 0
def prova(nome, f):
    global falhas
    try: print("ok    ", nome, f() or "", flush=True)
    except Exception as e: falhas += 1; print("FALHA ", nome, repr(e), flush=True)
def recusa(como):
    publicar(estraga=como)
    try: A.verificar()
    except ValueError as e: assert not (A.PASTA / "atual").exists(); return e
    raise AssertionError("aceitou")
prova("resumo alterado é recusado", lambda: recusa("resumo")); prova("arquivo trocado é recusado", lambda: recusa("arquivo"))
def igual(): publicar(versao=A.VERSAO); assert A.verificar() is None
prova("mesma versão: nada a fazer", igual)
def velho(): publicar(base="8.0.0"); assert A.verificar() is None and not (A.PASTA / "atual").exists()
prova("pacote do sistema velho demais: espera", velho)
lanca = lambda: subprocess.run([RAIZ / "linux/simba-remoto", "--nada"], capture_output=True, text=True, timeout=40)
def nova():
    publicar(); assert A.verificar()["versao"] == "9.0.0"; r = lanca(); assert "nova" in r.stdout and "versoes/9.0.0" in r.stdout, r; assert (A.PASTA / "abrindo").exists(); assert A.verificar()["versao"] == "9.0.0"
prova("baixa e o lançador passa a usar", nova)
def confirma(): A.abriu_bem(); assert not (A.PASTA / "abrindo").exists() and (A.PASTA / "versoes/9.0.0").exists()
prova("abriu bem: a marca sai e a versão fica", confirma)
def quebra():
    m = A.PASTA / "abrindo"; m.write_text(""); os.utime(m, (time.time() - 180,) * 2); (sistema / "simba_remoto/__main__.py").write_text("print('do sistema')"); r = lanca(); assert "do sistema" in r.stdout and not (A.PASTA / "atual").exists(), r
prova("versão que não abriu: volta à do sistema", quebra)
shutil.rmtree(d); sys.exit(bool(falhas))
