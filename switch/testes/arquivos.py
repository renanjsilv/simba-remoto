"""O núcleo do Switch contra o serviço de verdade do Simba (pc/simba_remoto/rede.py).
Uso: testes/arquivos.py <binário de testes/servidor.c>   (roda sozinho num espaço de rede isolado)"""
import concurrent.futures, hashlib, http.client, json, os, re, socket, ssl, subprocess, sys, tempfile, threading, time
from pathlib import Path
AQUI = Path(__file__).resolve().parent
if os.environ.get("ISOLADO") != "1":
    os.execvpe("unshare", ["unshare", "-Urn", sys.executable, __file__, os.path.abspath(sys.argv[1])], {**os.environ, "ISOLADO": "1"})
subprocess.run(["ip", "link", "set", "lo", "up"], check=True)
T = Path(tempfile.mkdtemp(prefix="simba-switch-")); os.chdir(T)
os.environ.update(HOME=str(T / "casa"), XDG_CONFIG_HOME=str(T / "casa/c"), XDG_RUNTIME_DIR=str(T / "run"), SIMBA_REMOTO_PORTA_ARQUIVOS="21130")
for d in ("casa/c/simba-remoto", "run", "sd/Nintendo/Album/2026/12/29", "sd/switch"): (T / d).mkdir(parents=True)
(T / "casa/c/simba-remoto/config.json").write_text('{"codigo":"111222333","nome":"PC de Teste"}')
sys.path.insert(0, str(AQUI.parents[1] / "pc"))
from simba_remoto import rede as R
SD, falhas = T / "sd", 0
def ok(n, c, x=""):
    global falhas; falhas += not c; print("ok   " if c else "FALHA", n, "" if c else x, flush=True)
def erro(fn):
    try: return ("passou", fn())
    except R.Erro as e: return (e.codigo, e.motivo)
(SD / "Nintendo/Album/2026/12/29/captura.jpg").write_bytes(os.urandom(300_000)); (SD / "Nintendo/Album/ação & 50%.txt").write_text("olá"); (SD / ".oculto").write_text("x")
grande = os.urandom(60_000_000); (SD / "grande.bin").write_bytes(grande); os.symlink("/etc", SD / "fora") if False else None
saida = open(T / "srv.log", "w+"); resp = T / "resp"
srv = subprocess.Popen([sys.argv[1], str(SD), "21120", str(resp)], stdout=saida, stderr=saida, env={**os.environ, "SIMBA_DIFUSAO": "127.0.0.1"})
time.sleep(1.5); aid = (T / "srv.log").read_text().split("\n")[0]; ok("identidade criada", re.fullmatch("[0-9a-f]{64}", aid), aid)
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.settimeout(3); u.sendto(b"SRFQ", ("127.0.0.1", 21120)); d = json.loads(u.recv(2048)[4:]); ok("responde quem é", d["id"] == aid and d["n"] == "Switch da Sala" and d["s"] == "switch", d)
r = R.Rede(lambda i: {"aceito": False}, lambda *a, **k: None, None); r._anuncio(d, "127.0.0.1"); ok("o Simba aceita o anúncio", aid in r.vizinhos, r.vizinhos)
ok("sem permissão não entra", erro(lambda: r._pedir_json(aid, "GET", "/lista?c=/"))[0] == 401)
def cru(m, c, corpo=None, cab={}):
    k = http.client.HTTPSConnection("127.0.0.1", 21120, context=ssl._create_unverified_context(), timeout=20); k.request(m, c, corpo, cab); x = k.getresponse(); b = x.read(); return x.status, b
ok("ficha inventada não entra", cru("GET", "/arq?c=/Cart%C3%A3o%20SD/grande.bin", None, {"Authorization": "Bearer x"})[0] == 401)
resp.write_text("nao"); ok("recusa chega", erro(lambda: r.pedir(aid)) == (403, "recusado")); ok("não insiste logo depois", erro(lambda: r.pedir(aid))[1].startswith("o pedido foi recusado"))
time.sleep(20.5); resp.write_text("sempre"); r.pedir(aid); ok("permissão dada", r.vizinhos and r._ficha(aid)); est = json.loads((SD / "config/simba-remoto/estado.json").read_text()); ok("guarda só o resumo da ficha", r._ficha(aid) not in json.dumps(est) and len(est["liberados"]) == 1, est)
L = lambda c: {i["n"]: i for i in r.listar_em(aid, c, novo=True)}
ok("pastas de entrada", set(L("/")) == {"Álbum", "Recebidos", "Cartão SD"}, L("/")); ok("lista com acento e tamanho", L("/Álbum")["ação & 50%.txt"]["t"] == 4 and L("/Álbum")["2026"]["d"], L("/Álbum"))
c = L("/Cartão SD"); ok("ocultos fora", ".oculto" not in c and "grande.bin" in c, c); ok("a chave do Switch não aparece", "simba-remoto" not in L("/Cartão SD/config"))
for p in ("/Cartão SD/config/simba-remoto/chave.der", "/Cartão SD/CONFIG/Simba-Remoto/chave.der", "/Cartão SD/config//SIMBA-~1/chave.der", "/Cartão SD/../x", "/Cartão SD/.oculto", "/Homebrew", "/Álbum/sdmc:/grande.bin", "/Álbum/..\\x", "/Álbum/%00", "/nada"):
    ok("recusa " + p, erro(lambda: L(p))[0] in (400, 404), erro(lambda: L(p)))
from urllib.parse import quote
def baixar(c, **cab):
    k, x = r.chamar(aid, "GET", "/arq?c=" + quote(c, safe=""), cab=cab); b = x.read(); k.close(); return x.status, b
t = time.time(); b = baixar("/Cartão SD/grande.bin")[1]; ok("arquivo de 60 MB igual", b == grande); print(f"      {60/(time.time()-t):.0f} MB/s")
ok("pedaço do meio", baixar("/Cartão SD/grande.bin", Range="bytes=1000-1999") == (206, grande[1000:2000])); ok("só o fim", baixar("/Cartão SD/grande.bin", Range="bytes=-10") == (206, grande[-10:]))
ok("faixa impossível", erro(lambda: baixar("/Cartão SD/grande.bin", Range="bytes=99999999-"))[0] == 416)
with concurrent.futures.ThreadPoolExecutor(7) as ex: ok("40 pedidos ao mesmo tempo", all(ex.map(lambda i: baixar("/Álbum/2026/12/29/captura.jpg")[1] == (SD / "Nintendo/Album/2026/12/29/captura.jpg").read_bytes() if i % 2 else "2026" in {x["n"] for x in r._pedir_json(aid, "GET", "/lista?c=" + quote("/Álbum"))["itens"]}, range(40))))
env = T / "env"; env.mkdir(); (env / "jogo ç.bin").write_bytes(grande[:20_000_000]); (env / "sub").mkdir(); (env / "sub/a.txt").write_text("a"); (env / "vazio").write_text("")
def enviar(arqs, dest=""):
    tid = r.enviar(aid, [str(a) for a in arqs], dest)["tid"]
    for _ in range(300):
        x = next(t for t in r.resumo()["transferencias"] if t["tid"] == tid)
        if x["estado"] in ("pronto", "erro"): return x
        time.sleep(.1)
    return x
x = enviar([env / "jogo ç.bin", env / "sub", env / "vazio"]); rec = SD / "Simba Remoto"
ok("enviar arquivos e pasta", x["estado"] == "pronto" and (rec / "jogo ç.bin").read_bytes() == grande[:20_000_000] and (rec / "sub/a.txt").read_text() == "a" and (rec / "vazio").exists(), x)
enviar([env / "vazio"]); ok("nunca substitui", (rec / "vazio (2)").exists(), os.listdir(rec)); x = enviar([env / "vazio"], "/Cartão SD/switch"); ok("enviar para uma pasta", (SD / "switch/vazio").exists(), x)
f = {"Authorization": f"Bearer {r._ficha(aid)}"}
ok("não grava na pasta da chave", cru("PUT", "/arq?c=" + quote("/Cartão SD/config/simba-remoto") + "&n=estado.json", b"{}", f)[0] == 404 and cru("POST", "/pasta", json.dumps({"c": "/Cartão SD/config", "n": "simba-x"}).encode(), f)[0] == 500)
ok("nome perigoso vira nome comum", cru("PUT", "/arq?c=~&n=" + quote("../../fugiu:1.txt"), b"x", f)[0] == 200 and (rec / "fugiu_1.txt").exists() and not (T / "fugiu:1.txt").exists(), os.listdir(rec))
s = ssl._create_unverified_context().wrap_socket(socket.create_connection(("127.0.0.1", 21120))); s.sendall(f"PUT /arq?c=~&n=meio.bin HTTP/1.1\r\nAuthorization: {f['Authorization']}\r\nContent-Length: 999999\r\n\r\nabc".encode()); time.sleep(.3); s.close(); time.sleep(.5)
ok("envio interrompido não deixa resto", not list(SD.rglob("*.simba-parte")) and not (rec / "meio.bin").exists(), os.listdir(rec))
for lixo in (b"\0" * 5000, b"GET\r\n\r\n", b"GET / HTTP/1.1\r\n" + b"a:b\r\n" * 100 + b"\r\n", b"GET /" + b"a" * 9000, b"POST /pedir HTTP/1.1\r\nContent-Length: -5\r\n\r\n", b"POST /pedir HTTP/1.1\r\nContent-Length: 3\r\n\r\n[1]", b"GET /arq?c=%zz HTTP/1.1\r\n\r\n"):
    s = ssl._create_unverified_context().wrap_socket(socket.create_connection(("127.0.0.1", 21120))); s.settimeout(3)
    try: s.sendall(lixo); s.recv(100)
    except OSError: pass
    s.close()
s = socket.create_connection(("127.0.0.1", 21120)); s.sendall(b"\x16\x03\x01" + os.urandom(400)); s.close(); ok("aguenta pedidos estragados", "itens" in r._pedir_json(aid, "GET", "/lista?c=/"))
(T / "sem-cartao").touch(); time.sleep(.3); ok("desligar uma pasta vale na hora", "Cartão SD" not in L("/") or time.sleep(1.1) or "Cartão SD" not in L("/")); ok("e fecha o caminho", erro(lambda: baixar("/Cartão SD/grande.bin"))[0] == 404)
srv.terminate(); srv.wait(15); (SD / "config/simba-remoto/estado.json").rename(SD / "config/simba-remoto/estado.json.novo")     # queda no meio da troca
srv = subprocess.Popen([sys.argv[1], str(SD), "21120", str(resp)], stdout=saida, stderr=saida, env={**os.environ, "SIMBA_DIFUSAO": "127.0.0.1"}); time.sleep(1.5)
ok("mesma identidade e permissão ao reabrir", "Álbum" in {i["n"] for i in r._pedir_json(aid, "GET", "/lista?c=/")["itens"]})
(T / "tirar").touch(); time.sleep(.4); ok("tirar a permissão corta o acesso", erro(lambda: r._pedir_json(aid, "GET", "/lista?c=/"))[0] == 401)
srv.terminate(); ok("fecha limpo", srv.wait(15) == 0)
log = (T / "srv.log").read_text(); ok("sem erros de memória", "ERROR" not in log and "WARNING" not in log and "runtime error" not in log, log[-3000:])
subprocess.run(["rm", "-rf", str(T)]); print("falhas:", falhas); os._exit(bool(falhas))
