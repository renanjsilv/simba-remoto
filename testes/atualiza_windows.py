"""No Windows de verdade: um .exe antigo, em segundo plano e sem ninguém usando, vira o novo sozinho.
Uso: atualiza_windows.py <antigo.exe> <versão nova> [pasta que faz o papel do GitHub]. Prova os dois modos sem administrador: avulso e instalado para a pessoa."""
import os, shutil, subprocess, sys, tempfile, time
from pathlib import Path
ANTIGO, NOVA = Path(sys.argv[1]), sys.argv[2]
LOCAL = Path(os.environ["LOCALAPPDATA"]); LOG = Path(os.environ["APPDATA"]) / "Simba Remoto/simba-remoto.log"
if len(sys.argv) > 3:
    import http.server, socketserver, threading
    class S(http.server.SimpleHTTPRequestHandler):
        def __init__(s, *a): super().__init__(*a, directory=sys.argv[3])
        def translate_path(s, p): return str(Path(sys.argv[3]) / Path(p).name)
        def log_message(s, *a): pass
    h = socketserver.ThreadingTCPServer(("127.0.0.1", 0), S); h.daemon_threads = True; threading.Thread(target=h.serve_forever, daemon=True).start(); os.environ["SIMBA_REMOTO_ATUALIZACOES"] = f"http://127.0.0.1:{h.server_address[1]}/"
def ps(c): return subprocess.run(["powershell", "-NoProfile", "-Command", c], capture_output=True, text=True).stdout.strip()
versao = lambda p: ps(f"(Get-Item '{p}').VersionInfo.ProductVersion")
rodando = lambda: set(ps("(Get-Process Simba*Remoto* -ErrorAction SilentlyContinue).Path").split("\n")) - {""}
def espera(f, seg, oque):
    fim = time.time() + seg
    while not (r := f()): assert time.time() < fim, oque; time.sleep(1)
    return r
def matar(): subprocess.run(["powershell", "-Command", "Stop-Process -Name Simba*Remoto* -Force -ErrorAction SilentlyContinue"]); time.sleep(2)
def prova(nome, alvo):
    shutil.rmtree(LOCAL / "Simba Remoto", True); alvo.parent.mkdir(parents=True, exist_ok=True); shutil.copy(ANTIGO, alvo); v = versao(alvo); assert v != NOVA, v
    t = time.time(); subprocess.Popen([str(alvo), "--segundo-plano"], cwd=alvo.parent)
    espera(lambda: versao(alvo) == NOVA, 240, f"não se atualizou: {versao(alvo)}"); s = time.time() - t
    espera(lambda: {x.lower() for x in rodando()} == {str(alvo).lower()}, 60, f"não reabriu: {rodando()}"); time.sleep(20); assert {x.lower() for x in rodando()} == {str(alvo).lower()}, "abriu e fechou"
    assert not list(alvo.parent.glob("*.novo")) and not list((LOCAL / "Simba Remoto/Atualizacao").glob("*.exe")), "sobraram arquivos"
    print(f"ok     {nome}: {v} -> {NOVA} em {s:.0f}s", flush=True); matar()
falhas = 0
for n, a in (("avulso", Path(tempfile.mkdtemp()).resolve() / "Simba Remoto (1).exe"), ("instalado para a pessoa", LOCAL / "Programs/Simba Remoto/SimbaRemoto.exe")):
    try: prova(n, a)
    except Exception as e: falhas += 1; print("FALHA ", n, repr(e), ps("Get-Process Simba*Remoto* | Format-Table Id,StartTime,MainWindowTitle,Path -AutoSize | Out-String -Width 250"), flush=True); matar()
def arquivos_de_programas():
    alvo = Path(os.environ["ProgramFiles"]) / "Simba Remoto/SimbaRemoto.exe"; alvo.parent.mkdir(exist_ok=True); shutil.copy(ANTIGO, alvo)
    subprocess.Popen([sys.argv[3] + "/novo.exe", f"--atualizar={alvo}"], cwd=sys.argv[3]); espera(lambda: versao(alvo) == NOVA, 60, versao(alvo)); espera(lambda: {x.lower() for x in rodando()} == {str(alvo).lower()}, 60, f"{rodando()}"); print("ok     Arquivos de Programas, com permissão", flush=True); matar()
if len(sys.argv) > 3:
    try: arquivos_de_programas()
    except Exception as e: falhas += 1; print("FALHA  Arquivos de Programas", repr(e), flush=True)
print(ps(r"(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SimbaRemoto').DisplayVersion")); print(LOG.read_text("utf-8", "replace")[-3000:] if falhas and LOG.exists() else ""); sys.exit(bool(falhas))
