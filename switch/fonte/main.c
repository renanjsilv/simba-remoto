/* A tela do Simba Remoto no Nintendo Switch (SDL2). No Linux compila igual, para ver e testar sem o console. */
#include "nucleo.h"
#include <SDL2/SDL.h>
#include <SDL2/SDL_ttf.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifdef __SWITCH__
#include <switch.h>
#define ROMFS "romfs:/"
#define RAIZ "sdmc:"
#else
#define ROMFS "romfs/"
#define RAIZ (getenv("SIMBA_RAIZ") ? getenv("SIMBA_RAIZ") : "/tmp/simba-switch")
#endif

typedef struct { Uint8 r, g, b; } Cor;
static const Cor FUNDO = {23, 24, 27}, CARTAO = {36, 37, 41}, FOCO = {58, 61, 70}, CLARO = {232, 232, 230}, TEXTO = {255, 255, 255},
                 FRACO = {160, 164, 172}, VERDE = {111, 207, 151}, AMBAR = {224, 160, 58}, VERMELHO = {226, 104, 104};
enum { CIMA = 1, BAIXO, OK, VOLTA, BOTAO_X, BOTAO_Y, SAIR, TOQUE = 100 };

static SDL_Renderer *r;
static SDL_Texture *logo;
static const void *fonte_dados; static int fonte_tam;
static TTF_Font *fontes[5];
static const int TAMANHOS[5] = {20, 24, 28, 36, 46};
enum { PEQUENA, NORMAL, MEDIA, GRANDE, TITULO };
static struct { SDL_Rect r; int acao; } alvos[32];
static int n_alvos;

static void cor(Cor c, int a) { SDL_SetRenderDrawColor(r, c.r, c.g, c.b, a); }

static void caixa(int x, int y, int l, int a, int raio, Cor c) {
    cor(c, 255);
    for (int i = 0; i < raio; i++) {
        int d = raio - (int)SDL_sqrt((double)raio * raio - (double)(raio - i) * (raio - i));
        SDL_RenderFillRect(r, &(SDL_Rect){x + d, y + i, l - 2 * d, 1});
        SDL_RenderFillRect(r, &(SDL_Rect){x + d, y + a - 1 - i, l - 2 * d, 1});
    }
    SDL_RenderFillRect(r, &(SDL_Rect){x, y + raio, l, a - 2 * raio});
}

/* escreve cortando com "…" no que não cabe em `max`; alinha: 0 esquerda, 1 centro, 2 direita. Devolve a largura. */
static int escreve(int f, int x, int y, int max, int alinha, Cor c, const char *s) {
    char b[512]; int l = 0, a = 0;
    snprintf(b, sizeof b - 4, "%s", s);
    if (!*b) return 0;
    TTF_SizeUTF8(fontes[f], b, &l, &a);
    for (size_t n = strlen(b); max && l > max && n; ) {
        do n--; while (n && (b[n] & 0xC0) == 0x80);
        strcpy(b + n, "…");
        TTF_SizeUTF8(fontes[f], b, &l, &a);
    }
    SDL_Surface *su = TTF_RenderUTF8_Blended(fontes[f], b, (SDL_Color){c.r, c.g, c.b, 255});
    if (!su) return 0;
    SDL_Texture *t = SDL_CreateTextureFromSurface(r, su);
    SDL_Rect d = {alinha == 1 ? x - su->w / 2 : alinha == 2 ? x - su->w : x, y, su->w, su->h};
    l = su->w;
    SDL_FreeSurface(su);
    if (t) { SDL_RenderCopy(r, t, NULL, &d); SDL_DestroyTexture(t); }
    return l;
}

static void alvo(int x, int y, int l, int a, int acao) { if (n_alvos < 32) { alvos[n_alvos].r = (SDL_Rect){x, y, l, a}; alvos[n_alvos++].acao = acao; } }

static void chave(int x, int y, bool sim) {
    caixa(x, y, 56, 30, 15, sim ? VERDE : FUNDO);
    caixa(x + (sim ? 29 : 3), y + 3, 24, 24, 12, sim ? FUNDO : FRACO);
}

/* letra do botão numa bolinha + o que ele faz; devolve onde terminou */
static int dica(int x, int y, const char *letra, const char *texto, int acao) {
    caixa(x, y, 32, 32, 16, CLARO);
    escreve(PEQUENA, x + 16, y + 3, 0, 1, FUNDO, letra);
    int l = escreve(PEQUENA, x + 42, y + 3, 0, 0, FRACO, texto);
    alvo(x - 6, y - 8, l + 56, 48, acao);
    return x + l + 76;
}

static const char *sistema(const char *so) {
    static const char *N[][2] = {{"android", "Android"}, {"windows", "Windows"}, {"simba", "Simba OS"}, {"linux", "Linux"}, {"switch", "Nintendo Switch"}};
    for (int i = 0; i < 5; i++) if (!strcmp(so, N[i][0])) return N[i][1];
    return "";
}

static void tamanho(char *d, size_t n, uint64_t b) {
    if (b >= 1u << 30) snprintf(d, n, "%.1f GB", b / 1073741824.0);
    else if (b >= 1u << 20) snprintf(d, n, "%.0f MB", b / 1048576.0);
    else snprintf(d, n, "%llu KB", (unsigned long long)(b + 1023) / 1024);
    char *p = strchr(d, '.'); if (p) *p = ',';
}

static void meu_ip(char *d, size_t n) {
    struct in_addr a = {.s_addr = plat_ip()};
    snprintf(d, n, "%s", a.s_addr ? inet_ntoa(a) : "");
}

static bool sistema_iniciar(char *nome, size_t n) {
    snprintf(nome, n, "Nintendo Switch");
#ifdef __SWITCH__
    SocketInitConfig rede = {.tcp_tx_buf_size = 0x10000, .tcp_rx_buf_size = 0x10000, .tcp_tx_buf_max_size = 0x40000, .tcp_rx_buf_max_size = 0x40000,
        .udp_tx_buf_size = 0x2400, .udp_rx_buf_size = 0xA500, .sb_efficiency = 8, .num_bsd_sessions = 12, .bsd_service_type = BsdServiceType_User};
    romfsInit();
    nifmInitialize(NifmServiceType_User);
    if (R_SUCCEEDED(setsysInitialize())) {
        SetSysDeviceNickName apelido;
        if (R_SUCCEEDED(setsysGetDeviceNickname(&apelido)) && *apelido.nickname) snprintf(nome, n, "%s", apelido.nickname);
        setsysExit();
    }
    appletSetFocusHandlingMode(AppletFocusHandlingMode_NoSuspend);       /* segue enviando com o menu HOME aberto */
    appletSetAutoSleepDisabled(true);
    PlFontData f;
    if (R_FAILED(plInitialize(PlServiceType_User)) || R_FAILED(plGetSharedFontByType(&f, PlSharedFontType_Standard))) return false;
    fonte_dados = f.address; fonte_tam = f.size;
    /* cada conexão parada à espera ocupa uma sessão; se o sistema não der tantas, serve com menos */
    for (; rede.num_bsd_sessions; rede.num_bsd_sessions -= 3) if (R_SUCCEEDED(socketInitialize(&rede))) return true;
    return false;
#else
    const char *c = getenv("SIMBA_FONTE");
    size_t k = 0;
    fonte_dados = SDL_LoadFile(c ? c : "/usr/share/fonts/noto/NotoSans-Regular.ttf", &k); fonte_tam = (int)k;
    return fonte_dados != NULL;
#endif
}

static void sistema_sair(void) {
#ifdef __SWITCH__
    socketExit(); plExit(); nifmExit(); romfsExit();
#endif
}

static int comando(const SDL_Event *e) {
    if (e->type == SDL_QUIT) return SAIR;
    if (e->type == SDL_JOYBUTTONDOWN) switch (e->jbutton.button) {       /* a ordem dos botões do SDL no Switch */
        case 0: return OK; case 1: return VOLTA; case 2: return BOTAO_X; case 3: return BOTAO_Y; case 10: return SAIR;
        case 13: case 17: case 21: return CIMA; case 15: case 19: case 23: return BAIXO;
    }
    if (e->type == SDL_KEYDOWN) switch (e->key.keysym.sym) {
        case SDLK_RETURN: return OK; case SDLK_ESCAPE: return VOLTA; case SDLK_x: return BOTAO_X; case SDLK_y: return BOTAO_Y; case SDLK_q: return SAIR;
        case SDLK_UP: return CIMA; case SDLK_DOWN: return BAIXO;
    }
    if (e->type == SDL_FINGERDOWN || e->type == SDL_MOUSEBUTTONDOWN) {
        SDL_Point p = {e->button.x, e->button.y};
        if (e->type == SDL_FINGERDOWN) p = (SDL_Point){(int)(e->tfinger.x * 1280), (int)(e->tfinger.y * 720)};
        else if (e->button.which == SDL_TOUCH_MOUSEID) return 0;
        for (int i = n_alvos - 1; i >= 0; i--) if (SDL_PointInRect(&p, &alvos[i].r)) return alvos[i].acao;
    }
    return 0;
}

int main(int argc, char **argv) {
    (void)argc; (void)argv;
    char nome[132], ip[32] = "", b[400], t1[32], t2[32];
    bool bom = sistema_iniciar(nome, sizeof nome);
    if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_JOYSTICK) || TTF_Init()) return 1;
    SDL_Window *w = SDL_CreateWindow("Simba Remoto", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, 1280, 720, 0);
    r = SDL_CreateRenderer(w, -1, SDL_RENDERER_PRESENTVSYNC);
    if (!r) r = SDL_CreateRenderer(w, -1, SDL_RENDERER_SOFTWARE);
    if (!r) return 1;
    SDL_RenderSetLogicalSize(r, 1280, 720);
    SDL_SetRenderDrawBlendMode(r, SDL_BLENDMODE_BLEND);
    for (int i = 0; i < 5; i++) if (!fonte_dados || !(fontes[i] = TTF_OpenFontRW(SDL_RWFromConstMem(fonte_dados, fonte_tam), 1, TAMANHOS[i]))) return 1;
    SDL_Surface *su = SDL_LoadBMP(ROMFS "logo.bmp");
    if (su) { logo = SDL_CreateTextureFromSurface(r, su); SDL_FreeSurface(su); }
    for (int i = 0; i < SDL_NumJoysticks() && i < 4; i++) SDL_JoystickOpen(i);
    bom = bom && nucleo_iniciar(RAIZ, nome, PORTA_PADRAO);

    int foco = 0, topo = 0, confirmar = -1;
    bool sempre = false, gravar = true, tinha = false, sair = false, muda = true;
    unsigned vistos = 0; double aviso_ate = 0, pediu_em = 0, ip_em = 0, desenho_em = 0;
    Situacao antes = {0};
    const char *foto = getenv("SIMBA_FOTO"); double inicio = plat_agora();
    while (!sair) {
#ifdef __SWITCH__
        if (!appletMainLoop()) break;
#endif
        double agora = plat_agora();
        Pasta pastas[MAX_PASTAS]; Liberado lib[64]; Pedido p;
        int np = nucleo_pastas(pastas), nl = nucleo_liberados(lib, 64), total = np + nl;
        bool tem = bom && nucleo_pedido(&p);
        if (tem && !tinha) { pediu_em = agora; sempre = false; gravar = true; confirmar = -1; }
        if (tem != tinha) muda = true;
        tinha = tem;

        SDL_Event e;
        while (SDL_PollEvent(&e)) {
            if (e.type == SDL_JOYDEVICEADDED) { SDL_JoystickOpen(e.jdevice.which); continue; }
            int c = comando(&e);
            if (!c) continue;
            muda = true;
            if (c == SAIR && !tem) { sair = true; break; }
            if (tem) {
                if (agora < pediu_em + 0.7) continue;                    /* um toque que já vinha não permite ninguém */
                if (c == OK || c == VOLTA) { nucleo_responder(c == OK, gravar, sempre); break; }
                if (c == BOTAO_X) sempre = !sempre;
                if (c == BOTAO_Y) gravar = !gravar;
                continue;
            }
            if (confirmar >= 0) {
                if (c == OK && confirmar < nl) nucleo_tirar(lib[confirmar].chave);
                if (c == OK || c == VOLTA) { confirmar = -1; break; }
                continue;
            }
            if (c >= TOQUE) { foco = c - TOQUE; c = OK; }
            if (c == CIMA && foco > 0) foco--;
            if (c == BAIXO && foco < total - 1) foco++;
            if (c == OK && foco < np) { nucleo_ligar_pasta(foco, !pastas[foco].ligada); break; }
            if (c == OK && foco < total) confirmar = foco - np;
        }
        if (foco >= total) foco = total - 1;
        if (confirmar >= nl) confirmar = -1;
        if (agora > ip_em) { meu_ip(ip, sizeof ip); ip_em = agora + 3; }
        Situacao s = nucleo_situacao();
        if (s.chegaram != vistos) { vistos = s.chegaram; aviso_ate = agora + 6; }
        if (memcmp(&s, &antes, sizeof s) || agora > desenho_em + 1) muda = true;
        if (!muda && !foto) { SDL_Delay(30); continue; }                 /* parado, quase não gasta bateria */
        muda = false; antes = s; desenho_em = agora; n_alvos = 0;

        cor(FUNDO, 255); SDL_RenderClear(r);
        if (logo) SDL_RenderCopy(r, logo, NULL, &(SDL_Rect){48, 30, 84, 84});
        escreve(TITULO, 152, 26, 0, 0, TEXTO, "Simba Remoto");
        escreve(NORMAL, 154, 82, 560, 0, FRACO, nome);
        bool no_ar = bom && s.no_ar && *ip;
        const char *est = !bom ? "Não foi possível iniciar" : no_ar ? "Visível na rede" : *s.erro && *ip ? s.erro : "Sem Wi-Fi";
        int l; TTF_SizeUTF8(fontes[NORMAL], est, &l, NULL);
        escreve(NORMAL, 1232, 38, 0, 2, no_ar ? TEXTO : AMBAR, est);
        caixa(1232 - l - 26, 48, 14, 14, 7, no_ar ? VERDE : AMBAR);
        escreve(PEQUENA, 1232, 74, 0, 2, FRACO, ip);

        caixa(48, 142, 560, 250, 18, CARTAO);
        escreve(MEDIA, 76, 160, 0, 0, TEXTO, "Como acessar este Switch");
        escreve(PEQUENA, 76, 212, 510, 0, FRACO, "1.  Deixe esta tela aberta, no mesmo Wi-Fi.");
        escreve(PEQUENA, 76, 250, 510, 0, FRACO, "2.  No computador ou celular, abra o Simba Remoto");
        escreve(PEQUENA, 76, 276, 510, 0, FRACO, "     em Arquivos (no Simba OS, no Explorador).");
        escreve(PEQUENA, 76, 314, 510, 0, FRACO, "3.  Escolha este aparelho e permita aqui.");
        escreve(PEQUENA, 76, 352, 510, 0, FRACO, "O que enviarem chega na pasta Recebidos.");

        caixa(48, 412, 560, 200, 18, CARTAO);
        escreve(MEDIA, 76, 430, 0, 0, TEXTO, s.conexoes ? "Transferindo" : "Atividade");
        tamanho(t1, sizeof t1, s.recebidos); tamanho(t2, sizeof t2, s.enviados);
        snprintf(b, sizeof b, "Recebido: %s      Enviado: %s", t1, t2);
        escreve(PEQUENA, 76, 482, 510, 0, FRACO, b);
        if (s.chegaram) {
            snprintf(b, sizeof b, "Último, de %s:", s.de);
            escreve(PEQUENA, 76, 526, 510, 0, FRACO, b);
            escreve(NORMAL, 76, 554, 510, 0, agora < aviso_ate ? VERDE : TEXTO, s.ultimo);
        } else escreve(PEQUENA, 76, 526, 510, 0, FRACO, "Nada recebido ainda.");

        /* pastas e aparelhos: uma lista só, para andar com o direcional */
        const int LIN = 54, VISIVEIS = 8;
        if (foco < topo) topo = foco;
        if (foco >= topo + VISIVEIS - (foco >= np)) topo = foco - VISIVEIS + 1 + (foco >= np);
        if (topo < 0) topo = 0;
        caixa(632, 142, 600, 470, 18, CARTAO);
        int y = 152;
        if (!topo) { escreve(PEQUENA, 660, y, 0, 0, FRACO, "Pastas que os outros podem ver"); y += 34; }
        for (int i = topo; i < total + (nl == 0) && y + LIN <= 606; i++) {
            if (i == np) {
                escreve(PEQUENA, 660, y + 6, 0, 0, FRACO, "Entram sem perguntar"); y += 38;
                if (!nl) { escreve(PEQUENA, 660, y + 6, 540, 0, FRACO, "Nenhum aparelho ainda."); break; }
                if (y + LIN > 606) break;
            }
            if (i == foco) caixa(642, y, 580, LIN - 4, 12, FOCO);
            if (i < np) {
                escreve(NORMAL, 660, y + 9, 420, 0, pastas[i].existe ? TEXTO : FRACO, pastas[i].nome);
                chave(1148, y + 10, pastas[i].ligada);
            } else {
                const Liberado *q = &lib[i - np];
                int x = 660 + escreve(NORMAL, 660, y + 9, 300, 0, TEXTO, q->nome);
                snprintf(b, sizeof b, "%s%s%s", sistema(q->so), *sistema(q->so) ? " · " : "", q->gravar ? "vê e envia" : "só vê");
                escreve(PEQUENA, x + 14, y + 13, 1100 - x, 0, FRACO, b);
                escreve(PEQUENA, 1204, y + 13, 0, 2, VERMELHO, "Tirar");
            }
            alvo(642, y, 580, LIN - 4, TOQUE + i);
            y += LIN;
        }
        if (!tem && confirmar < 0) {
            int x = dica(660, 650, "A", foco < np ? "Ligar ou desligar" : "Tirar acesso", OK);
            dica(x, 650, "+", "Sair", SAIR);
        }

        if (tem || confirmar >= 0) {
            n_alvos = 0;
            cor((Cor){0, 0, 0}, 170); SDL_RenderFillRect(r, &(SDL_Rect){0, 0, 1280, 720});
        }
        if (tem) {
            caixa(290, 120, 700, 480, 24, CARTAO);
            escreve(GRANDE, 640, 138, 640, 1, TEXTO, p.nome);
            escreve(NORMAL, 640, 184, 640, 1, TEXTO, "quer ver os arquivos deste Switch");
            snprintf(b, sizeof b, "%s%s%s  ·  %s", p.ap, *p.ap && *sistema(p.so) ? " · " : "", sistema(p.so), p.ip);
            escreve(PEQUENA, 640, 222, 640, 1, FRACO, b);
            strcpy(b, "Vai ver: ");
            for (int i = 0, k = 0; i < np; i++) if (pastas[i].ligada && pastas[i].existe) { if (k++) strcat(b, ", "); strcat(b, pastas[i].nome); }
            escreve(PEQUENA, 640, 252, 640, 1, FRACO, b);
            for (int i = 0; i < 2; i++) {
                int yy = 296 + i * 66;
                caixa(330, yy, 620, 56, 14, FOCO);
                caixa(346, yy + 12, 32, 32, 16, CLARO);
                escreve(PEQUENA, 362, yy + 15, 0, 1, FUNDO, i ? "Y" : "X");
                escreve(NORMAL, 394, yy + 11, 460, 0, TEXTO, i ? "Também pode enviar arquivos" : "Nunca mais perguntar");
                chave(878, yy + 13, i ? gravar : sempre);
                alvo(330, yy, 620, 56, i ? BOTAO_Y : BOTAO_X);
            }
            caixa(330, 452, 300, 64, 16, FOCO); escreve(NORMAL, 480, 467, 0, 1, TEXTO, "B   Recusar"); alvo(330, 452, 300, 64, VOLTA);
            caixa(650, 452, 300, 64, 16, CLARO); escreve(NORMAL, 800, 467, 0, 1, FUNDO, "A   Permitir"); alvo(650, 452, 300, 64, OK);
            snprintf(b, sizeof b, "Recusa sozinho em %d s", (int)(p.ate - agora) + 1);
            escreve(PEQUENA, 640, 544, 0, 1, FRACO, b);
        } else if (confirmar >= 0) {
            caixa(340, 230, 600, 250, 24, CARTAO);
            snprintf(b, sizeof b, "Tirar o acesso de %s?", lib[confirmar].nome);
            escreve(MEDIA, 640, 262, 540, 1, TEXTO, b);
            escreve(PEQUENA, 640, 312, 540, 1, FRACO, "Para entrar de novo, vai precisar pedir permissão.");
            caixa(380, 382, 250, 64, 16, FOCO); escreve(NORMAL, 505, 397, 0, 1, TEXTO, "B   Cancelar"); alvo(380, 382, 250, 64, VOLTA);
            caixa(650, 382, 250, 64, 16, CLARO); escreve(NORMAL, 775, 397, 0, 1, FUNDO, "A   Tirar"); alvo(650, 382, 250, 64, OK);
        }
        if (foto && agora - inicio > (getenv("SIMBA_ESPERA") ? atof(getenv("SIMBA_ESPERA")) : 1)) {
            SDL_Surface *f = SDL_CreateRGBSurfaceWithFormat(0, 1280, 720, 32, SDL_PIXELFORMAT_ARGB8888);
            SDL_RenderReadPixels(r, NULL, SDL_PIXELFORMAT_ARGB8888, f->pixels, f->pitch);
            SDL_SaveBMP(f, foto); SDL_FreeSurface(f); sair = true;
        }
        SDL_RenderPresent(r);
    }
    if (bom) nucleo_parar();
    SDL_Quit();
    sistema_sair();
    return 0;
}
