"""No Windows de verdade: um .exe antigo, em segundo plano e sem ninguém usando, vira o novo sozinho.
Uso: atualiza_windows.py <antigo.exe> <versão nova>. Prova os dois modos sem administrador: avulso e instalado para a pessoa."""
import os, shutil, subprocess, sys, tempfile, time
from pathlib import Path
ANTIGO, NOVA = Path(sys.argv[1]), sys.argv[2]
LOCAL = Path(os.environ["LOCALAPPDATA"]); LOG = Path(os.environ["APPDATA"]) / "Simba Remoto/simba-remoto.log"
def ps(c): return subprocess.run(["powershell", "-NoProfile", "-Command", c], capture_output=True, text=True).stdout.strip()
versao = lambda p: ps(f"(Get-Item '{p}').VersionInfo.ProductVersion")
rodando = lambda: set(ps("(Get-Process SimbaRemoto* -ErrorAction SilentlyContinue).Path").split("\n")) - {""}
def espera(f, seg, oque):
    fim = time.time() + seg
    while not (r := f()): assert time.time() < fim, oque; time.sleep(1)
    return r
def matar(): subprocess.run(["powershell", "-Command", "Stop-Process -Name SimbaRemoto* -Force -ErrorAction SilentlyContinue"]); time.sleep(2)
def prova(nome, alvo):
    shutil.rmtree(LOCAL / "Simba Remoto", True); alvo.parent.mkdir(parents=True, exist_ok=True); shutil.copy(ANTIGO, alvo); v = versao(alvo); assert v != NOVA, v
    t = time.time(); subprocess.Popen([str(alvo), "--segundo-plano"], cwd=alvo.parent)
    espera(lambda: versao(alvo) == NOVA, 240, f"não se atualizou: {versao(alvo)}"); s = time.time() - t
    espera(lambda: {x.lower() for x in rodando()} == {str(alvo).lower()}, 60, f"não reabriu: {rodando()}"); time.sleep(12); assert rodando(), "abriu e fechou"
    assert not list(alvo.parent.glob("*.novo")) and not list((LOCAL / "Simba Remoto/Atualizacao").glob("*.exe")), "sobraram arquivos"
    print(f"ok     {nome}: {v} -> {NOVA} em {s:.0f}s", flush=True); matar()
falhas = 0
for n, a in (("avulso", Path(tempfile.mkdtemp()).resolve() / "Simba Remoto (1).exe"), ("instalado para a pessoa", LOCAL / "Programs/Simba Remoto/SimbaRemoto.exe")):
    try: prova(n, a)
    except Exception as e: falhas += 1; print("FALHA ", n, repr(e), flush=True); matar()
print(ps(r"(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SimbaRemoto').DisplayVersion")); print(LOG.read_text("utf-8", "replace")[-3000:] if falhas and LOG.exists() else ""); sys.exit(bool(falhas))
