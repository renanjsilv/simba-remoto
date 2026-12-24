"""Logos do Simba Remoto em pixel art, no estilo do retrato do Simba (grade 42x42, cinzas)."""
from PIL import Image

PAL = {
    "G": (16, 16, 16, 255),     # contorno
    "w": (150, 150, 152, 255),  # pelo
    "l": (200, 200, 202, 255),  # orelha clara / brilho
    "d": (70, 70, 72, 255),     # listras / bigode
    "T": (245, 245, 245, 255),  # dentes / focinho
    "g": (234, 234, 232, 255),  # fundo do azulejo
    "#": (200, 200, 198, 255),  # borda do azulejo
    "s": (44, 46, 50, 255),     # tela
    "S": (96, 98, 104, 255),    # brilho da tela
    "m": (120, 120, 124, 255),  # metal
}
N = 42


def espelhar(metades):
    return [m + m[::-1] for m in metades]


def azulejo():
    g = [["."] * N for _ in range(N)]
    for y in range(1, N - 1):
        for x in range(1, N - 1):
            g[y][x] = "g"
    # cantos arredondados em degraus + borda
    cortes = {1: 5, 2: 3, 3: 2, 4: 2, 5: 1}
    for y in range(N):
        for x in range(N):
            dy = min(y - 1, N - 2 - y) + 1
            dx = min(x - 1, N - 2 - x) + 1
            c = cortes.get(dy, 0)
            if dx <= c - 1 or y in (0, N - 1) or x in (0, N - 1):
                g[y][x] = "."
    for y in range(N):
        for x in range(N):
            if g[y][x] == "g" and any(
                    not (0 <= y + a < N and 0 <= x + b < N) or g[y + a][x + b] == "."
                    for a, b in ((0, 1), (1, 0), (0, -1), (-1, 0))):
                g[y][x] = "#"
    return g


def colar(g, sprite, x0, y0):
    for j, linha in enumerate(sprite):
        for i, c in enumerate(linha):
            if c not in ". " and 0 <= y0 + j < N and 0 <= x0 + i < N:
                g[y0 + j][x0 + i] = c


def retangulo(g, x0, y0, x1, y1, c):
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            g[y][x] = c


def render(g, celula=12, borda=4):
    tam = N * celula + 2 * borda
    im = Image.new("RGBA", (tam, tam), (0, 0, 0, 0))
    px = im.load()
    for y in range(N):
        for x in range(N):
            c = g[y][x]
            if c == ".":
                continue
            for a in range(celula):
                for b in range(celula):
                    px[borda + x * celula + b, borda + y * celula + a] = PAL[c]
    return im


# cabeça do gato, 22 de largura (metade esquerda espelhada)
CABECA = espelhar([
    "..G........",
    "..GG.......",
    "..GlG......",
    "..GllG.....",
    "..GlllGGGGG",
    "..GwllwwdwG"[:-1] + "d",
    ".Gwwwlwwdww",
    ".Gwwwwwwwww",
    ".GwGGwwwwww",
    ".GwwGGGwwww",
    "GwwGGlGGwww",
    "GwwwGGGwwww",
    "Gwwwwwwwwww",
    "ddddwwwwGGG",
    "GwwdddwTTTG",
    ".GwwwwTTGGG",
    ".GwwwwTTGTG",
    "..GGwwwTGGG",
    "....GGwTTTT",
    "......GGGGG",
])

if __name__ == "__main__":
    g = azulejo()
    colar(g, CABECA, 10, 10)
    render(g).resize((252, 252), Image.NEAREST).save("/tmp/logo/cabeca.png")
