from PIL import Image, ImageDraw, ImageFont
from pixel import N, azulejo, colar, espelhar, render, retangulo

CABECA = espelhar([
    "..G........",
    "..GG.......",
    "..GlG......",
    "..GllG.....",
    "..GlllGGGGG",
    "..Gwllwdwdw",
    ".Gwwwlwwdww",
    ".Gwwwwwwwww",
    ".GwGGwwwwww",
    ".GwwGGGwwww",
    "GwwwGlGGwww",
    "GwwwGGGGwww",
    "Gwwwwwwwwww",
    "GwwwwwwwwGG",
    "ddddwwwTTTG",
    "GwwdddTTGGG",
    ".GwwwTTGTGG",
    ".GwwwTTGGGG",
    "..GGwwTTGGG",
    "....GGwTTTT",
    "......GGGGG",
])
SINAL = [
    "...GGGGG...",
    ".GG.....GG.",
    "G...GGG...G",
    "..GG...GG..",
    ".....G.....",
    "....GGG....",
]
CURSOR = [
    "G........",
    "GG.......",
    "GTG......",
    "GTTG.....",
    "GTTTG....",
    "GTTTTG...",
    "GTTTTTG..",
    "GTTTTTTG.",
    "GTTTTTTTG",
    "GTTTGGGGG",
    "GTTG.....",
    "GTG......",
    "GG.......",
]
PATA = [
    ".GGGGG.",
    "GwwwwwG",
    "GwdwdwG",
]


def contorno(g, x0, y0, x1, y1, fundo):
    retangulo(g, x0, y0, x1, y1, "G")
    retangulo(g, x0 + 1, y0 + 1, x1 - 1, y1 - 1, fundo)


def c1_notebook():
    g = azulejo()
    colar(g, CABECA, 10, 5)
    # tampa do notebook (vista de trás) cobrindo o queixo
    contorno(g, 7, 21, 34, 34, "l")
    retangulo(g, 8, 22, 33, 22, "T")
    colar(g, SINAL, 15, 25)
    # base/teclado
    retangulo(g, 5, 35, 36, 36, "G")
    retangulo(g, 6, 35, 35, 35, "m")
    # patas sobre a tampa
    colar(g, PATA, 9, 19)
    colar(g, PATA, 26, 19)
    return g


def monitor(g, x0, y0, x1, y1):
    contorno(g, x0, y0, x1, y1, "s")
    meio = (x0 + x1) // 2
    retangulo(g, meio - 2, y1 + 1, meio + 2, y1 + 3, "G")
    retangulo(g, meio - 1, y1 + 1, meio + 1, y1 + 2, "m")
    retangulo(g, meio - 7, y1 + 4, meio + 7, y1 + 5, "G")
    retangulo(g, meio - 6, y1 + 4, meio + 6, y1 + 4, "m")


SINAL_G = [
    "....GGGGG....",
    "..GGGGGGGGG..",
    ".GG.......GG.",
    "GG..GGGGG..GG",
    "...GGGGGGG...",
    "..GG.....GG..",
    ".....GGG.....",
    ".....GGG.....",
]


def c2_tela_sinal():
    g = azulejo()
    monitor(g, 6, 10, 35, 33)
    colar(g, CABECA, 10, 12)
    retangulo(g, 7, 33, 34, 33, "G")
    colar(g, SINAL_G, 14, 2)
    return g


def c3_tela_cursor():
    g = azulejo()
    monitor(g, 6, 5, 35, 29)
    colar(g, CABECA, 10, 7)
    colar(g, CURSOR, 25, 15)
    return g


def c4_ondas():
    g = azulejo()
    colar(g, CABECA, 10, 11)
    pequena = ["...GG", "..GG.", ".GG..", ".GG..", ".GG..", ".GG..", "..GG.", "...GG"]
    grande = ["....GG", "...GG.", "..GG..", ".GG...", ".GG...", ".GG...", ".GG...", ".GG...",
              "..GG..", "...GG.", "....GG"]
    colar(g, pequena, 5, 19)
    colar(g, grande, 1, 17)
    colar(g, [l[::-1] for l in pequena], 32, 19)
    colar(g, [l[::-1] for l in grande], 35, 17)
    return g


if __name__ == "__main__":
    nomes = [("1 · Espiando no notebook", c1_notebook), ("2 · Na tela, com sinal", c2_tela_sinal),
             ("3 · Na tela, com o cursor", c3_tela_cursor), ("4 · Transmitindo", c4_ondas)]
    lado = 300
    folha = Image.new("RGBA", (lado * 4 + 50, lado + 60), (28, 28, 30, 255))
    d = ImageDraw.Draw(folha)
    try:
        fonte = ImageFont.truetype("/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf", 16)
    except OSError:
        fonte = ImageFont.load_default()
    for k, (nome, f) in enumerate(nomes):
        im = render(f())
        im.save(f"/tmp/logo/conceito-{k+1}.png")
        p = im.resize((lado - 20, lado - 20), Image.NEAREST)
        folha.paste(p, (10 + k * (lado + 10), 10), p)
        d.text((14 + k * (lado + 10), lado + 10), nome, fill=(230, 230, 230), font=fonte)
    folha.save("/tmp/logo/conceitos.png")
