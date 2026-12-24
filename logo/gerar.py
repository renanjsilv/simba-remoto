"""Gera o ícone do Simba Remoto ("Espiando no notebook") em todos os formatos:
Android (mipmaps + imagem do app), Linux (hicolor + imagem da janela), Windows (.ico, .png, MSIX)."""
from pathlib import Path
from PIL import Image
import conceitos as C
from pixel import N, PAL


def salvar_svg(g, destino, celula=24, borda=8):
    tam = N * celula + 2 * borda
    linhas = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {tam} {tam}" shape-rendering="crispEdges">']
    for y, row in enumerate(g):
        x = 0
        while x < N:
            c = row[x]
            if c == ".":
                x += 1
                continue
            x2 = x + 1
            while x2 < N and row[x2] == c:
                x2 += 1
            r, gr, b, _ = PAL[c]
            linhas.append(
                f'<rect x="{borda + x * celula}" y="{borda + y * celula}" '
                f'width="{(x2 - x) * celula}" height="{celula}" fill="#{r:02x}{gr:02x}{b:02x}"/>'
            )
            x = x2
    linhas.append("</svg>\n")
    destino.parent.mkdir(parents=True, exist_ok=True)
    destino.write_text("".join(linhas))

H = Path.home()
APP = H / "Work/simba-remoto/app"
PC = H / "simba-os/pacotes/simba-remoto/raiz"
WIN = H / "Work/simba-remoto/windows"

g = C.c1_notebook()
mestre = C.render(g, celula=24, borda=8)          # 1024 px, nítido


def em(n):
    return mestre.resize((n, n), Image.LANCZOS)


em(512).save(Path(__file__).with_name("simba-remoto-512.png"))
mestre.save(Path(__file__).with_name("simba-remoto-1024.png"))
# Android
for pasta, n in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
    em(n).save(APP / f"android/app/src/main/res/mipmap-{pasta}/ic_launcher.png", optimize=True)
em(512).save(APP / "assets/simba.png", optimize=True)
# Linux
for n in (16, 22, 24, 32, 48, 64, 128, 256, 512):
    em(n).save(PC / f"usr/share/icons/hicolor/{n}x{n}/apps/com.simba.Remoto.png", optimize=True)
salvar_svg(g, PC / "usr/share/icons/hicolor/scalable/apps/com.simba.Remoto.svg")
em(128).save(PC / "usr/lib/simba-remoto/simba_remoto/simba.png", optimize=True)
# Windows
em(128).save(WIN / "simba.png", optimize=True)
em(256).save(WIN / "simba.ico", sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
A = WIN / "msix-assets"
em(150).save(A / "Square150x150Logo.png")
em(44).save(A / "Square44x44Logo.png")
em(50).save(A / "StoreLogo.png")
larga = Image.new("RGBA", (310, 150), (0, 0, 0, 0))
larga.paste(em(150), (80, 0))
larga.save(A / "Wide310x150Logo.png")
em(300).save(H / "Work/simba-remoto/loja-microsoft/logo-300.png")
print("ok")
