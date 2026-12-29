"""Prova da troca de arquivos: dois "aparelhos" em redes virtuais separadas (sem root e sem tocar na rede real).
Uso: python3 testes/rede_arquivos.py   (se reabre sozinho dentro de um espaço isolado)"""
import json, os, pathlib, shutil, ssl, subprocess, sys, tempfile, time
AQUI = pathlib.Path(__file__).resolve()
PC = AQUI.parent.parent / "pc"

def sh(c): subprocess.run(c, shell=True, check=True)

if len(sys.argv) == 1:
    sys.exit(subprocess.call(["unshare", "-Urnm", sys.executable, str(AQUI), "dentro"]))

if sys.argv[1] == "lado":              # um aparelho: roda o serviço de verdade
    os.execv(sys.executable, [sys.executable, "-m", "simba_remoto", "--arquivos"])

T = pathlib.Path(tempfile.mkdtemp(prefix="sr-arquivos-"))
sh("ip link set lo up; mount -t tmpfs none /run; mkdir -p /run/netns")
sh("ip netns add b && ip link add va type veth peer name vb netns b && ip addr add 10.9.0.1/24 broadcast + dev va && ip link set va up"
   " && ip -n b addr add 10.9.0.2/24 broadcast + dev vb && ip -n b link set vb up && ip -n b link set lo up")
def lado(n, resposta):
    casa = T / n
    for d in ("Documentos", "Downloads", "Imagens", ".config", "run"): (casa / d).mkdir(parents=True)
    (casa / "run").chmod(0o700)
    (casa / ".config/user-dirs.dirs").write_text('XDG_DOCUMENTS_DIR="$HOME/Documentos"\nXDG_DOWNLOAD_DIR="$HOME/Downloads"\nXDG_PICTURES_DIR="$HOME/Imagens"\n')
    amb = {**os.environ, "HOME": str(casa), "XDG_CONFIG_HOME": str(casa / ".config"), "XDG_STATE_HOME": str(casa / "st"), "XDG_DATA_HOME": str(casa / "dt"),
           "XDG_RUNTIME_DIR": str(casa / "run"), "PYTHONPATH": str(PC), "SIMBA_REMOTO_TESTE_ARQUIVOS": resposta,
           "SIMBA_REMOTO_PASTA": str(casa / "Downloads"), "DBUS_SESSION_BUS_ADDRESS": "unix:path=/nada"}
    (casa / ".config/simba-remoto").mkdir()
    (casa / ".config/simba-remoto/config.json").write_text(json.dumps({"codigo": "111222333", "nome": f"PC {n}"}))
    pre = ["ip", "netns", "exec", "b"] if n == "b" else []
    return casa, amb, pre, subprocess.Popen(pre + [sys.executable, str(AQUI), "lado"], env=amb)
A, ambA, _, pA = lado("a", "nao"); B, ambB, _, pB = lado("b", "sempre")

def api(acao, dados=None, amb=ambA, pre=()):
    c = "import json,sys;from simba_remoto import rede\ntry: print(json.dumps(rede.local(sys.argv[1], json.loads(sys.argv[2]))))\nexcept rede.Erro as e: print(json.dumps({'erro':e.codigo,'motivo':e.motivo}))"
    return json.loads(subprocess.check_output([*pre, sys.executable, "-c", c, acao, json.dumps(dados)], env=amb))
def ate(fn, s=12):
    for _ in range(s * 10):
        try:
            if r := fn(): return r
        except Exception: pass
        time.sleep(.1)
    raise SystemExit("tempo esgotado")
def ok(nome, cond, extra=""):
    print(("ok    " if cond else "FALHA ") + nome, extra if not cond else ""); global ruim; ruim += not cond
ruim = 0
try:
    (B / "Documentos/Relatório #1 & 50%.txt").write_text("olá")
    (B / "Documentos/.segredo").write_text("x"); (B / ".config/fora.txt").write_text("fora")
    (B / "Documentos/atalho").symlink_to(B / ".config"); (B / "Documentos/sub").mkdir()
    grande = os.urandom(30_000_000); (B / "Imagens/g.bin").write_bytes(grande)
    b = ate(lambda: next(a for a in api("estado")["aparelhos"] if a["perto"])); t0 = time.time()
    ok("achou o outro pela rede", b["nome"] == "PC b" and not b["liberado"], b)
    r = api("abrir", {"id": b["id"]}); ok("permissão e pasta", bool(r.get("pasta")), r)
    P = pathlib.Path(r["pasta"])
    ok("pastas", sorted(os.listdir(P)) == ["Documentos", "Downloads", "Imagens"], os.listdir(P))
    ok("sem ocultos nem atalho para fora", sorted(os.listdir(P / "Documentos")) == ["Relatório #1 & 50%.txt", "sub"], os.listdir(P / "Documentos"))
    ok("ler nome difícil", (P / "Documentos/Relatório #1 & 50%.txt").read_text() == "olá")
    t0 = time.time(); ok("arquivo grande igual", (P / "Imagens/g.bin").read_bytes() == grande); print("      30 MB em %.2f s" % (time.time() - t0))
    with open(P / "Imagens/g.bin", "rb") as f: f.seek(20_000_000); ok("ler no meio", f.read(1000) == grande[20_000_000:20_001_000])
    for nome, fn in (("não apaga", lambda: os.remove(P / "Imagens/g.bin")), ("não renomeia", lambda: os.rename(P / "Imagens/g.bin", P / "Imagens/h")), ("não grava por cima", lambda: open(P / "Imagens/g.bin", "wb"))):
        try: fn(); ok(nome, False)
        except OSError: ok(nome, True)
    (A / "x.txt").write_text("um"); (A / "pasta/dentro").mkdir(parents=True); (A / "pasta/dentro/y.txt").write_text("dois"); (A / "pasta/vazio.txt").write_text("")
    def envia(destino, *arqs):
        tid = api("enviar", {"id": b["id"], "arquivos": [str(A / a) for a in arqs], "destino": destino})["tid"]
        return ate(lambda: next(t for t in api("estado")["transferencias"] if t["tid"] == tid and t["estado"] in ("pronto", "erro")))
    r = envia("", "x.txt", "pasta"); R = B / "Downloads/Simba Remoto"
    ok("enviar arquivo e pasta", r["estado"] == "pronto" and (R / "x.txt").read_text() == "um" and (R / "pasta/dentro/y.txt").read_text() == "dois" and (R / "pasta/vazio.txt").exists(), r)
    envia("", "x.txt"); ok("não substitui", (R / "x (2).txt").exists())
    r = envia("/Documentos/sub", "x.txt"); ok("enviar para uma pasta", (B / "Documentos/sub/x.txt").exists(), r)
    r = envia("/Documentos/../../.config", "x.txt"); ok("destino fora é recusado", r["estado"] == "erro", r)
    r = envia("/Documentos/atalho", "x.txt"); ok("destino por atalho é recusado", r["estado"] == "erro" and not (B / ".config/x.txt").exists(), r)
    ok("sem restos de envio", not list(B.rglob("*.simba-parte")))
    ctx = ssl._create_unverified_context(); import http.client
    def cru(met, cam, cab={}):
        c = http.client.HTTPSConnection("10.9.0.2", 21120, context=ctx, timeout=5); c.request(met, cam, headers=cab); return c.getresponse().status
    l = api("lista", {"id": b["id"], "c": "/Documentos"}).get("itens"); ok("lista inteira para o explorador", l and {i["n"] for i in l} == set(os.listdir(P / "Documentos")), l)
    ok("sem ficha não entra", cru("GET", "/lista?c=/") == 401 and cru("GET", "/arq?c=/Documentos/x", {"Authorization": "Bearer x"}) == 401)
    ok("API local não sai pela rede", cru("GET", "/api/estado") in (401, 404) and cru("PROPFIND", "/dav/x") == 501)
    netb = ["ip", "netns", "exec", "b"]
    a = ate(lambda: next(x for x in api("estado", None, ambB, netb)["aparelhos"] if x["perto"]))
    r = api("abrir", {"id": a["id"]}, ambB, netb); ok("recusa chega a quem pediu", r.get("erro") == 403, r)
    r = api("abrir", {"id": a["id"]}, ambB, netb); ok("não insiste logo depois", r.get("motivo", "").startswith("o pedido foi recusado"), r)
    lib = api("estado", None, ambB, netb)["liberados"]; ok("aparelho lembrado", len(lib) == 1 and "ficha" not in lib[0], lib)
    api("ajustes", {"tirar": lib[0]["id"]}, ambB, netb); time.sleep(5)
    try: os.listdir(P / "Documentos"); ok("tirar a permissão corta o acesso", False)
    except OSError: ok("tirar a permissão corta o acesso", True)
    ok("e o outro lado volta a pedir", ate(lambda: not api("estado")["aparelhos"][0]["liberado"]))
    api("abrir", {"id": b["id"]}); pB.terminate(); pB.wait(5)
    t0 = time.time(); ate(lambda: not api("estado")["aparelhos"][0]["perto"], 30); ok("saiu da rede", True); print("      percebeu em %.0f s" % (time.time() - t0))
    ok("e a pasta foi solta", not os.path.ismount(P))
    print("memória do serviço:", [l for l in open(f"/proc/{pA.pid}/status") if l.startswith("VmRSS")][0].strip())
finally:
    for p in (pA, pB): p.terminate(); p.wait(8)
    shutil.rmtree(T, ignore_errors=True)
print("falhas:", ruim); sys.exit(bool(ruim))
