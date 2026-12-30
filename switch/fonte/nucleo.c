#include "nucleo.h"

#include <arpa/inet.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <netinet/in.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#include <mbedtls/ecp.h>
#include <mbedtls/pk.h>
#include <mbedtls/sha256.h>
#include <mbedtls/ssl.h>
#include <mbedtls/x509_crt.h>

#include "../terceiros/cJSON.h"

#define MAX_CON 8
#define BLOCO (128 * 1024)
#define PRAZO_PEDIDO 60
#define PRAZO_FICHA (12 * 3600)        /* aceite sem "nunca mais perguntar" */
#define MAX_CURTAS 32
#define CAMINHO 1024
#ifdef __SWITCH__
#define SEM_SINAL 0                    /* lá não existe SIGPIPE */
#else
#define SEM_SINAL MSG_NOSIGNAL
#endif

static struct { const char *nome, *onde; bool padrao; } PASTAS[MAX_PASTAS] = {
    {"Álbum", "/Nintendo/Album", true},          /* capturas de tela e vídeos */
    {"Recebidos", "/Simba Remoto", true},
    {"Cartão SD", "", true},
    {"Homebrew", "/switch", false},
};

static char raiz[256], base[300], meu_nome[132], meu_id[65];
static int porta;
static atomic_bool sair;
static pthread_t fio_tcp, fio_udp;
static pthread_mutex_t trava = PTHREAD_MUTEX_INITIALIZER, trava_nome = PTHREAD_MUTEX_INITIALIZER;
static cJSON *estado;                            /* {pastas:{nome:bool}, liberados:{chave:{ficha,nome,so,gravar}}} */
static struct { char ficha[65], nome[132]; bool gravar; double ate; } curtas[MAX_CURTAS];
static struct { char ip[20]; double ate; } castigo[16];
static Situacao sit;
static struct { bool ativo, respondido, aceito, gravar, sempre; Pedido p; } ped;
static mbedtls_x509_crt cert;
static mbedtls_pk_context chave;
static unsigned char chave_der[512]; static size_t chave_n;

/* ───────────── miudezas */
static int sorteio(void *x, unsigned char *b, size_t n) { (void)x; plat_aleatorio(b, n); return 0; }

static void hex(char *d, const unsigned char *b, int n) { for (int i = 0; i < n; i++) sprintf(d + 2 * i, "%02x", b[i]); d[2 * n] = 0; }

static void resumo(char *d, const void *b, size_t n) {
    unsigned char h[32];
    mbedtls_sha256_ret(b, n, h, 0);
    hex(d, h, 32);
}

static bool iguais(const char *a, const char *b) {        /* sem revelar pelo tempo onde diferem */
    if (strlen(a) != 64 || strlen(b) != 64) return false;
    unsigned char d = 0;
    for (int i = 0; i < 64; i++) d |= a[i] ^ b[i];
    return !d;
}

/* tamanho de um caractere UTF-8 válido em s; 0 se inválido */
static int utf8(const unsigned char *s) {
    if (s[0] < 0x80) return 1;
    int n = s[0] >= 0xF0 && s[0] < 0xF5 ? 4 : s[0] >= 0xE0 && s[0] < 0xF0 ? 3 : s[0] >= 0xC2 && s[0] < 0xE0 ? 2 : 0;
    for (int i = 1; i < n; i++) if ((s[i] & 0xC0) != 0x80) return 0;
    if ((s[0] == 0xE0 && s[1] < 0xA0) || (s[0] == 0xED && s[1] > 0x9F) || (s[0] == 0xF0 && s[1] < 0x90) || (s[0] == 0xF4 && s[1] > 0x8F)) return 0;
    return n;
}

/* texto vindo de fora para mostrar: sem controles nem bytes quebrados, até `max` letras */
static void limpo(char *d, size_t cabe, const char *s, int max) {
    size_t k = 0;
    while (s && *s && max > 0) {
        int n = utf8((const unsigned char *)s);
        if (!n) { s++; continue; }
        bool controle = (n == 1 && ((unsigned char)*s < 32 || *s == 127)) || (n == 2 && (unsigned char)s[0] == 0xC2 && (unsigned char)s[1] < 0xA0)
            || (n == 3 && (unsigned char)s[0] == 0xE2 && (unsigned char)s[1] == 0x80 && (unsigned char)s[2] >= 0xA8 && (unsigned char)s[2] <= 0xAE);
        if (!controle) { if (k + n >= cabe) break; memcpy(d + k, s, n); k += n; max--; }
        s += n;
    }
    d[k] = 0;
}

static const char *txt(const cJSON *o, const char *k) {
    const cJSON *v = cJSON_GetObjectItemCaseSensitive(o, k);
    return cJSON_IsString(v) ? v->valuestring : "";
}

static char *ler_arquivo(const char *c, size_t *n) {
    FILE *f = fopen(c, "rb");
    if (!f) return NULL;
    char *b = malloc(256 * 1024 + 1);
    *n = b ? fread(b, 1, 256 * 1024, f) : 0;
    fclose(f);
    if (b) b[*n] = 0;
    return b;
}

/* Grava num arquivo novo e troca. No Switch rename não passa por cima: por isso ler() aceita o ".novo" que ficou. */
static bool gravar_arquivo(const char *nome, const void *b, size_t n) {
    char a[400], t[410];
    snprintf(a, sizeof a, "%s/%s", base, nome);
    snprintf(t, sizeof t, "%s.novo", a);
    FILE *f = fopen(t, "wb");
    if (!f) return false;
    bool ok = fwrite(b, 1, n, f) == n;
    ok = !fclose(f) && ok;
    if (!ok) { remove(t); return false; }
    remove(a);
    return !rename(t, a);
}

static char *ler_guardado(const char *nome, size_t *n) {
    char a[400];
    snprintf(a, sizeof a, "%s/%s", base, nome);
    char *b = ler_arquivo(a, n);
    if (b) return b;
    strcat(a, ".novo");
    return ler_arquivo(a, n);
}

static void salvar(void) {                                /* com a trava */
    char *s = cJSON_PrintUnformatted(estado);
    if (s) { gravar_arquivo("estado.json", s, strlen(s)); free(s); }
}

/* ───────────── identidade: certificado próprio, criado aqui; o id é o SHA-256 dele */
static bool identidade(void) {
    size_t nc = 0, nk = 0;
    char *c = ler_guardado("certificado.der", &nc), *k = ler_guardado("chave.der", &nk);
    bool ok = c && k && nc && nk && !mbedtls_x509_crt_parse_der(&cert, (unsigned char *)c, nc) && !mbedtls_pk_parse_key(&chave, (unsigned char *)k, nk, NULL, 0)
        && !mbedtls_pk_check_pair(&cert.pk, &chave);
    free(c); free(k);
    if (!ok) {
        mbedtls_x509_crt_free(&cert); mbedtls_x509_crt_init(&cert);
        mbedtls_pk_free(&chave); mbedtls_pk_init(&chave);
        unsigned char b[2048], s[16];
        mbedtls_x509write_cert w; mbedtls_mpi serie;
        mbedtls_x509write_crt_init(&w); mbedtls_mpi_init(&serie);
        plat_aleatorio(s, sizeof s); s[0] = (s[0] & 0x7F) | 1;
        int n = 0, m = 0;
        ok = !mbedtls_pk_setup(&chave, mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY))
            && !mbedtls_ecp_gen_key(MBEDTLS_ECP_DP_SECP256R1, mbedtls_pk_ec(chave), sorteio, NULL)
            && !mbedtls_mpi_read_binary(&serie, s, sizeof s) && !mbedtls_x509write_crt_set_serial(&w, &serie)
            && !mbedtls_x509write_crt_set_subject_name(&w, "CN=Simba Remoto") && !mbedtls_x509write_crt_set_issuer_name(&w, "CN=Simba Remoto")
            && !mbedtls_x509write_crt_set_validity(&w, "20200101000000", "20600101000000");
        mbedtls_x509write_crt_set_version(&w, MBEDTLS_X509_CRT_VERSION_3);
        mbedtls_x509write_crt_set_md_alg(&w, MBEDTLS_MD_SHA256);
        mbedtls_x509write_crt_set_subject_key(&w, &chave);
        mbedtls_x509write_crt_set_issuer_key(&w, &chave);
        ok = ok && (n = mbedtls_x509write_crt_der(&w, b, sizeof b, sorteio, NULL)) > 0
            && !mbedtls_x509_crt_parse_der(&cert, b + sizeof b - n, n) && gravar_arquivo("certificado.der", b + sizeof b - n, n)
            && (m = mbedtls_pk_write_key_der(&chave, b, sizeof b)) > 0 && gravar_arquivo("chave.der", b + sizeof b - m, m);
        memset(b, 0, sizeof b);
        mbedtls_x509write_crt_free(&w); mbedtls_mpi_free(&serie);
    }
    if (!ok) return false;
    unsigned char b[512];
    int n = mbedtls_pk_write_key_der(&chave, b, sizeof b);
    if (n <= 0) return false;
    memcpy(chave_der, b + sizeof b - n, chave_n = n);
    memset(b, 0, sizeof b);
    resumo(meu_id, cert.raw.p, cert.raw.len);
    return true;
}

/* ───────────── pastas e caminhos */
static bool pasta_ligada(int i) {
    const cJSON *v = cJSON_GetObjectItemCaseSensitive(cJSON_GetObjectItemCaseSensitive(estado, "pastas"), PASTAS[i].nome);
    return cJSON_IsBool(v) ? cJSON_IsTrue(v) : PASTAS[i].padrao;
}

static bool eh_pasta(const char *c) { struct stat s; return !stat(c, &s) && S_ISDIR(s.st_mode); }

static void onde_fica(int i, char *d, size_t n) { snprintf(d, n, "%s%s%s", raiz, PASTAS[i].onde, *PASTAS[i].onde ? "" : "/"); }

/* A chave deste aparelho mora no cartão: nunca aparece nem é aceita, seja qual for a pasta de entrada
   (o cartão não distingue maiúsculas, e o começo do nome cobre também a forma curta "SIMBA-~1"). */
static bool secreto(const char *c) {
    const char *r = c + strlen(raiz);
    while (*r == '/') r++;
    if (strncasecmp(r, "config", 6) || r[6] != '/') return false;
    r += 6;
    while (*r == '/') r++;
    return !strncasecmp(r, "simba-", 6);
}

/* "/Álbum/2026/a.jpg" → caminho no cartão, sem nunca sair das pastas ligadas. 0 = achou; 1 = é a raiz (lista de pastas); -1 = não. */
static int resolver(const char *c, bool envio, char *d) {
    char parte[256];
    int nivel = 0;
    size_t k = 0;
    while (*c) {
        while (*c == '/') c++;
        if (!*c) break;
        size_t n = strcspn(c, "/");
        if (n >= sizeof parte || *c == '.') return -1;
        memcpy(parte, c, n); parte[n] = 0; c += n;
        for (char *p = parte; *p; p++) if (*p == '\\' || *p == ':' || (unsigned char)*p < 32) return -1;
        if (!nivel++) {
            if (envio && !strcmp(parte, "~")) { snprintf(d, CAMINHO, "%s/Simba Remoto", raiz); mkdir(d, 0777); }
            else {
                int i = 0;
                pthread_mutex_lock(&trava);
                while (i < MAX_PASTAS && (strcmp(PASTAS[i].nome, parte) || !pasta_ligada(i))) i++;
                pthread_mutex_unlock(&trava);
                if (i == MAX_PASTAS) return -1;
                onde_fica(i, d, CAMINHO);
            }
            k = strlen(d);
            if (k && d[k - 1] == '/') d[--k] = 0;         /* "sdmc:/" + "/nome" */
        } else {
            if (k + n + 2 > CAMINHO) return -1;
            d[k++] = '/'; memcpy(d + k, parte, n + 1); k += n;
        }
    }
    if (!nivel) return 1;
    if (secreto(d)) return -1;
    if (k == strlen(raiz)) strcpy(d + k, "/");            /* a raiz do cartão precisa da barra */
    return 0;
}

static void nome_seguro(char *d, size_t cabe, const char *s) {
    const char *b = strrchr(s, '/'); if (b) s = b + 1;
    b = strrchr(s, '\\'); if (b) s = b + 1;
    limpo(d, cabe < 200 ? cabe : 200, s, 180);
    for (char *p = d; *p; p++) if (strchr("<>:\"/\\|?*", *p)) *p = '_';
    size_t i = strspn(d, ". ");
    memmove(d, d + i, strlen(d + i) + 1);
    for (size_t n = strlen(d); n && (d[n - 1] == '.' || d[n - 1] == ' '); n--) d[n - 1] = 0;
    if (!*d) strcpy(d, "arquivo");
}

static bool existe(const char *c) { struct stat s; return !stat(c, &s); }

/* nunca substitui: "foto.jpg" vira "foto (2).jpg" */
static bool nome_livre(char *d, size_t cabe, const char *dir, const char *nome) {
    const char *ext = strrchr(nome, '.');
    if (!ext || ext == nome) ext = nome + strlen(nome);
    const char *b = dir[strlen(dir) - 1] == '/' ? "" : "/";
    int n = snprintf(d, cabe, "%s%s%s", dir, b, nome);
    for (int i = 2; n > 0 && (size_t)n < cabe && existe(d) && i < 10000; i++)
        n = snprintf(d, cabe, "%s%s%.*s (%d)%s", dir, b, (int)(ext - nome), nome, i, ext);
    return n > 0 && (size_t)n < cabe && !existe(d) && !secreto(d);
}

/* ───────────── HTTP sobre TLS */
typedef struct {
    int s; mbedtls_ssl_context ssl; mbedtls_ssl_config conf; mbedtls_pk_context chave; char ip[20]; bool caiu;
    unsigned char b[8192]; size_t ini, fim;
    char metodo[8], alvo[4096], auth[128], faixa[64]; int64_t tam;
} Con;

static int bio_manda(void *x, const unsigned char *b, size_t n) {
    ssize_t r;
    do r = send(((Con *)x)->s, b, n, SEM_SINAL); while (r < 0 && errno == EINTR && !sair);
    return r < 0 ? MBEDTLS_ERR_SSL_INTERNAL_ERROR : (int)r;
}

static int bio_recebe(void *x, unsigned char *b, size_t n) {
    ssize_t r;
    do r = recv(((Con *)x)->s, b, n, 0); while (r < 0 && errno == EINTR && !sair);
    return r < 0 ? MBEDTLS_ERR_SSL_TIMEOUT : (int)r;
}

static bool manda(Con *c, const void *b, size_t n) {
    const unsigned char *p = b;
    while (n && !c->caiu) {
        int r = sair ? -1 : mbedtls_ssl_write(&c->ssl, p, n);
        if (r <= 0) c->caiu = true; else { p += r; n -= r; }
    }
    return !c->caiu;
}

static int recebe(Con *c, void *b, size_t n) {
    if (c->ini < c->fim) {
        size_t k = c->fim - c->ini < n ? c->fim - c->ini : n;
        memcpy(b, c->b + c->ini, k); c->ini += k;
        return (int)k;
    }
    int r = c->caiu || sair ? -1 : mbedtls_ssl_read(&c->ssl, b, n);
    if (r <= 0) { c->caiu = true; return -1; }
    return r;
}

static bool linha(Con *c, char *d, size_t cabe) {
    size_t k = 0;
    for (;;) {
        if (c->ini == c->fim) {
            int r = recebe(c, c->b, sizeof c->b);
            if (r <= 0) return false;
            c->ini = 0; c->fim = r;
        }
        char x = c->b[c->ini++];
        if (x == '\n') break;
        if (k + 1 >= cabe) return false;
        d[k++] = x;
    }
    if (k && d[k - 1] == '\r') k--;
    d[k] = 0;
    return true;
}

static void cabecalho(Con *c, int codigo, const char *tipo, int64_t tam, const char *mais) {
    char b[512];
    int n = snprintf(b, sizeof b, "HTTP/1.1 %d x\r\nContent-Type: %s\r\nContent-Length: %lld\r\n%sConnection: close\r\n\r\n", codigo, tipo, (long long)tam, mais);
    manda(c, b, n);
}

static void responde(Con *c, int codigo, cJSON *o) {
    char *s = cJSON_PrintUnformatted(o);
    cJSON_Delete(o);
    if (!s) return;
    cabecalho(c, codigo, "application/json; charset=utf-8", strlen(s), "");
    if (strcmp(c->metodo, "HEAD")) manda(c, s, strlen(s));
    free(s);
}

static void erro(Con *c, int codigo, const char *motivo) {
    cJSON *o = cJSON_CreateObject();
    cJSON_AddBoolToObject(o, "ok", false);
    cJSON_AddStringToObject(o, "motivo", motivo);
    responde(c, codigo, o);
}

static bool param(const char *alvo, const char *k, char *d, size_t cabe) {
    const char *p = strchr(alvo, '?');
    size_t nk = strlen(k);
    *d = 0;
    while (p && *++p) {
        if (!strncmp(p, k, nk) && p[nk] == '=') {
            size_t j = 0;
            for (p += nk + 1; *p && *p != '&'; p++) {
                char x = *p == '+' ? ' ' : *p;
                if (x == '%') {
                    if (!isxdigit((unsigned char)p[1]) || !isxdigit((unsigned char)p[2])) return false;
                    char h[3] = {p[1], p[2], 0};
                    x = (char)strtol(h, NULL, 16); p += 2;
                    if (!x) return false;
                }
                if (j + 1 >= cabe) return false;
                d[j++] = x;
            }
            d[j] = 0;
            return true;
        }
        p = strchr(p, '&');
    }
    return true;
}

static cJSON *corpo(Con *c) {
    if (c->tam < 0 || c->tam > 256 * 1024) return NULL;
    char *b = malloc(c->tam + 1);
    if (!b) return NULL;
    int64_t k = 0;
    while (k < c->tam) { int r = recebe(c, b + k, c->tam - k); if (r <= 0) { free(b); return NULL; } k += r; }
    b[k] = 0;
    cJSON *o = cJSON_Parse(b);
    free(b);
    if (o && !cJSON_IsObject(o)) { cJSON_Delete(o); o = NULL; }
    return o;
}

/* 0 = entrou; senão já respondeu o erro */
static int quem(Con *c, bool gravar, char *nome, bool *pode) {
    char h[65] = "";
    bool achou = false, g = false;
    if (!strncmp(c->auth, "Bearer ", 7)) resumo(h, c->auth + 7, strlen(c->auth + 7));
    pthread_mutex_lock(&trava);
    double agora = plat_agora();
    for (int i = 0; *h && i < MAX_CURTAS && !achou; i++)
        if (curtas[i].ate > agora && iguais(curtas[i].ficha, h)) { achou = true; g = curtas[i].gravar; strcpy(nome, curtas[i].nome); }
    const cJSON *v;
    if (*h && !achou) cJSON_ArrayForEach(v, cJSON_GetObjectItemCaseSensitive(estado, "liberados"))
        if (iguais(txt(v, "ficha"), h)) { achou = true; g = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(v, "gravar")); limpo(nome, 132, txt(v, "nome"), 40); break; }
    pthread_mutex_unlock(&trava);
    if (!achou) { erro(c, 401, "precisa de permissão"); return -1; }
    if (gravar && !g) { erro(c, 403, "este aparelho não aceita receber arquivos seus"); return -1; }
    *pode = g;
    return 0;
}

static cJSON *cartao(void) {
    cJSON *o = cJSON_CreateObject();
    cJSON_AddStringToObject(o, "id", meu_id);
    cJSON_AddStringToObject(o, "n", meu_nome);
    cJSON_AddStringToObject(o, "s", "switch");
    cJSON_AddNumberToObject(o, "p", porta);
    cJSON_AddNumberToObject(o, "v", 1);
    return o;
}

static void item(cJSON *l, const char *n, bool d, double t, double m) {
    cJSON *o = cJSON_CreateObject();
    cJSON_AddStringToObject(o, "n", n);
    cJSON_AddBoolToObject(o, "d", d);
    cJSON_AddNumberToObject(o, "t", t);
    cJSON_AddNumberToObject(o, "m", m > 0 ? m : 0);
    cJSON_AddItemToArray(l, o);
}

typedef struct { char *n; bool d; double t, m; } Achado;
static int compara(const void *a, const void *b) {
    const Achado *x = a, *y = b;
    return x->d != y->d ? (int)y->d - (int)x->d : strcasecmp(x->n, y->n);
}

static void listar(Con *c, bool gravar) {
    char p[CAMINHO], d[CAMINHO], f[CAMINHO + 300];
    int r = param(c->alvo, "c", p, sizeof p) ? resolver(p, false, d) : -1;
    if (r < 0) return erro(c, 404, "não encontrado");
    cJSON *l = cJSON_CreateArray();
    struct stat s;
    if (r == 1) {
        for (int i = 0; i < MAX_PASTAS; i++) {
            onde_fica(i, d, sizeof d);
            pthread_mutex_lock(&trava); bool sim = pasta_ligada(i); pthread_mutex_unlock(&trava);
            if (sim && !stat(d, &s) && S_ISDIR(s.st_mode)) item(l, PASTAS[i].nome, true, 0, s.st_mtime);
        }
    } else {
        DIR *dir = opendir(d);
        if (!dir) { cJSON_Delete(l); return erro(c, existe(d) ? 400 : 404, "não encontrado"); }
        Achado *a = NULL; size_t n = 0, cabe = 0;
        struct dirent *e;
        const char *b = d[strlen(d) - 1] == '/' ? "" : "/";
        while ((e = readdir(dir)) && n < 50000 && !sair) {
            bool bom = e->d_name[0] != '.';
            for (const char *q = e->d_name; bom && *q; ) { int k = utf8((const unsigned char *)q); if (!k) bom = false; q += k; }
            if (!bom || (size_t)snprintf(f, sizeof f, "%s%s%s", d, b, e->d_name) >= sizeof f || secreto(f) || stat(f, &s)) continue;
            if (!S_ISDIR(s.st_mode) && !S_ISREG(s.st_mode)) continue;
            if (n == cabe) { Achado *x = realloc(a, (cabe = cabe ? cabe * 2 : 256) * sizeof *a); if (!x) break; a = x; }
            a[n].n = strdup(e->d_name); if (!a[n].n) break;
            a[n].d = S_ISDIR(s.st_mode); a[n].t = a[n].d ? 0 : (double)s.st_size; a[n].m = (double)s.st_mtime; n++;
        }
        closedir(dir);
        if (n) qsort(a, n, sizeof *a, compara);
        for (size_t i = 0; i < n; i++) { item(l, a[i].n, a[i].d, a[i].t, a[i].m); free(a[i].n); }
        free(a);
    }
    cJSON *o = cJSON_CreateObject();
    cJSON_AddItemToObject(o, "itens", l);
    cJSON_AddBoolToObject(o, "gravar", gravar);
    responde(c, 200, o);
}

static const char *tipo_de(const char *n) {
    static const char *T[][2] = {{"jpg", "image/jpeg"}, {"jpeg", "image/jpeg"}, {"png", "image/png"}, {"mp4", "video/mp4"}, {"txt", "text/plain; charset=utf-8"},
                                 {"json", "application/json"}, {"pdf", "application/pdf"}, {"zip", "application/zip"}, {"mp3", "audio/mpeg"}};
    const char *e = strrchr(n, '.');
    for (size_t i = 0; e && i < sizeof T / sizeof *T; i++) if (!strcasecmp(e + 1, T[i][0])) return T[i][1];
    return "application/octet-stream";
}

static void mandar_arquivo(Con *c) {
    char p[CAMINHO], d[CAMINHO], mais[128] = "Accept-Ranges: bytes\r\n";
    struct stat s;
    if (!param(c->alvo, "c", p, sizeof p) || resolver(p, false, d) || stat(d, &s) || !S_ISREG(s.st_mode)) return erro(c, 404, "não encontrado");
    int64_t tam = s.st_size, ini = 0, fim = tam;
    int codigo = 200;
    if (!strncmp(c->faixa, "bytes=", 6) && !strchr(c->faixa, ',') && strchr(c->faixa, '-')) {
        const char *x = c->faixa + 6, *y = strchr(x, '-') + 1;
        if (*x != '-') { ini = strtoll(x, NULL, 10); if (*y) { fim = strtoll(y, NULL, 10); fim = fim >= tam ? tam : fim + 1; } }
        else { ini = tam - strtoll(y, NULL, 10); if (ini < 0) ini = 0; }
        if (ini < 0 || ini >= tam || ini >= fim) return erro(c, 416, "faixa inválida");
        codigo = 206;
        snprintf(mais, sizeof mais, "Accept-Ranges: bytes\r\nContent-Range: bytes %lld-%lld/%lld\r\n", (long long)ini, (long long)fim - 1, (long long)tam);
    }
    FILE *f = fopen(d, "rb");
    char *b = malloc(BLOCO);
    if (!f || !b || fseeko(f, ini, SEEK_SET)) { if (f) fclose(f); free(b); return erro(c, 500, "não consegui ler o arquivo"); }
    setvbuf(f, NULL, _IONBF, 0);
    cabecalho(c, codigo, tipo_de(d), fim - ini, mais);
    for (int64_t resta = strcmp(c->metodo, "HEAD") ? fim - ini : 0; resta > 0; ) {
        size_t n = fread(b, 1, resta < BLOCO ? resta : BLOCO, f);
        if (!n || !manda(c, b, n)) { c->caiu = true; break; }
        resta -= n;
        pthread_mutex_lock(&trava); sit.enviados += n; pthread_mutex_unlock(&trava);
    }
    fclose(f);
    free(b);
}

static void receber(Con *c, const char *de) {
    char p[CAMINHO], d[CAMINHO], nome[512], n[256], parte[CAMINHO + 64], fim[CAMINHO + 300], sufixo[17];
    unsigned char s[8];
    if (c->tam < 0) return erro(c, 411, "faltou o tamanho");
    if (!param(c->alvo, "c", p, sizeof p) || !param(c->alvo, "n", nome, sizeof nome) || resolver(*p ? p : "~", true, d) || !eh_pasta(d))
        return erro(c, 404, "a pasta não existe mais");
    struct statvfs v;
    if (!statvfs(d, &v) && (uint64_t)v.f_bavail * v.f_frsize < (uint64_t)c->tam + (64u << 20)) return erro(c, 507, "não há espaço no outro aparelho");
    nome_seguro(n, sizeof n, *nome ? nome : "arquivo");
    plat_aleatorio(s, 8); hex(sufixo, s, 8);
    snprintf(parte, sizeof parte, "%s/.%s.simba-parte", d, sufixo);
    FILE *f = fopen(parte, "wb");
    char *b = malloc(BLOCO);
    if (!f || !b) { if (f) { fclose(f); remove(parte); } free(b); return erro(c, 500, "não consegui gravar no cartão"); }
    setvbuf(f, NULL, _IONBF, 0);
    bool ok = true;
    for (int64_t resta = c->tam; resta > 0 && ok; ) {
        size_t k = 0, quer = resta < BLOCO ? resta : BLOCO;                /* o cartão é bem mais rápido em blocos grandes */
        while (k < quer) { int r = recebe(c, b + k, quer - k); if (r <= 0) break; k += r; }
        if (k < quer) { fclose(f); remove(parte); free(b); return; }       /* a conexão caiu no meio */
        ok = fwrite(b, 1, k, f) == k;
        resta -= k;
        pthread_mutex_lock(&trava); sit.recebidos += k; pthread_mutex_unlock(&trava);
    }
    ok = !fclose(f) && ok;
    free(b);
    if (!ok) {
        remove(parte);
        return erro(c, 507, c->tam >= 4294967295LL ? "o cartão do Switch (FAT32) não aceita arquivos de 4 GB ou mais" : "não consegui gravar no cartão");
    }
    pthread_mutex_lock(&trava_nome);
    ok = nome_livre(fim, sizeof fim, d, n) && !rename(parte, fim);
    pthread_mutex_unlock(&trava_nome);
    if (!ok) { remove(parte); return erro(c, 500, "não consegui salvar"); }
    const char *final = strrchr(fim, '/') + 1;
    char resta[16];
    param(c->alvo, "resta", resta, sizeof resta);
    pthread_mutex_lock(&trava);
    sit.chegaram++;
    snprintf(sit.ultimo, sizeof sit.ultimo, "%s", final);
    snprintf(sit.de, sizeof sit.de, "%s", de);
    pthread_mutex_unlock(&trava);
    cJSON *o = cJSON_CreateObject();
    cJSON_AddBoolToObject(o, "ok", true);
    cJSON_AddStringToObject(o, "n", final);
    responde(c, 200, o);
}

static void nova_pasta(Con *c) {
    char d[CAMINHO], n[256], fim[CAMINHO + 300];
    cJSON *o = corpo(c);
    if (!o) return erro(c, 400, "pedido inválido");
    const char *onde = txt(o, "c");
    int r = resolver(*onde ? onde : "~", true, d);
    nome_seguro(n, sizeof n, *txt(o, "n") ? txt(o, "n") : "Pasta");
    cJSON_Delete(o);
    if (r || !eh_pasta(d)) return erro(c, 404, "a pasta não existe mais");
    pthread_mutex_lock(&trava_nome);
    bool ok = nome_livre(fim, sizeof fim, d, n) && !mkdir(fim, 0777);
    pthread_mutex_unlock(&trava_nome);
    if (!ok) return erro(c, 500, "não consegui criar a pasta");
    o = cJSON_CreateObject();
    cJSON_AddBoolToObject(o, "ok", true);
    cJSON_AddStringToObject(o, "n", strrchr(fim, '/') + 1);
    responde(c, 200, o);
}

static void castigar(const char *ip) {                    /* com a trava */
    int k = 0;
    for (int i = 0; i < 16; i++) { if (!strcmp(castigo[i].ip, ip)) { k = i; break; } if (castigo[i].ate < castigo[k].ate) k = i; }
    snprintf(castigo[k].ip, sizeof castigo[k].ip, "%s", ip);
    castigo[k].ate = plat_agora() + 20;
}

static void pedir(Con *c) {
    cJSON *o = corpo(c);
    if (!o) return erro(c, 400, "pedido inválido");
    pthread_mutex_lock(&trava);
    double agora = plat_agora();
    const char *nao = ped.ativo ? "há outro pedido esperando resposta" : NULL;
    for (int i = 0; i < 16; i++) if (castigo[i].ate > agora && !strcmp(castigo[i].ip, c->ip)) nao = "o pedido foi recusado há pouco; tente de novo em alguns segundos";
    char id[33] = "";
    if (!nao) {
        memset(&ped, 0, sizeof ped);
        ped.ativo = true;
        limpo(ped.p.nome, sizeof ped.p.nome, txt(o, "nome"), 40);
        if (!*ped.p.nome) strcpy(ped.p.nome, "Alguém");
        limpo(ped.p.ap, sizeof ped.p.ap, txt(o, "ap"), 40);
        limpo(ped.p.so, sizeof ped.p.so, txt(o, "so"), 10);
        limpo(id, sizeof id, txt(o, "id"), 32);
        snprintf(ped.p.ip, sizeof ped.p.ip, "%s", c->ip);
        ped.p.ate = agora + PRAZO_PEDIDO;
    }
    pthread_mutex_unlock(&trava);
    cJSON_Delete(o);
    if (nao) return erro(c, 429, nao);
    bool fim = false;
    while (!fim && !sair) {
        usleep(100 * 1000);
        pthread_mutex_lock(&trava); fim = ped.respondido || plat_agora() > ped.p.ate; pthread_mutex_unlock(&trava);
    }
    o = cJSON_CreateObject();
    pthread_mutex_lock(&trava);
    if (!ped.respondido || !ped.aceito) {
        castigar(c->ip);
        cJSON_AddBoolToObject(o, "ok", false);
        cJSON_AddStringToObject(o, "motivo", ped.respondido ? "recusado" : "ninguém respondeu");
    } else {
        unsigned char s[32]; char ficha[65], h[65];
        plat_aleatorio(s, 32); hex(ficha, s, 32);
        resumo(h, ficha, 64);
        if (ped.sempre) {
            cJSON *l = cJSON_GetObjectItemCaseSensitive(estado, "liberados"), *v = cJSON_CreateObject();
            /* o id de quem pede não é provado: um pedido novo nunca derruba um aparelho já liberado */
            char k[65]; unsigned char x[8];
            plat_aleatorio(x, 8);
            size_t n = snprintf(k, sizeof k, "%s-", id); hex(k + n, x, 8);
            cJSON_AddStringToObject(v, "ficha", h);
            cJSON_AddStringToObject(v, "nome", ped.p.nome);
            cJSON_AddStringToObject(v, "so", ped.p.so);
            cJSON_AddBoolToObject(v, "gravar", ped.gravar);
            cJSON_AddItemToObject(l, k, v);
            salvar();
        } else {
            int k = 0;
            for (int i = 1; i < MAX_CURTAS; i++) if (curtas[i].ate < curtas[k].ate) k = i;
            strcpy(curtas[k].ficha, h); strcpy(curtas[k].nome, ped.p.nome);
            curtas[k].gravar = ped.gravar; curtas[k].ate = plat_agora() + PRAZO_FICHA;
        }
        cJSON_AddBoolToObject(o, "ok", true);
        cJSON_AddStringToObject(o, "ficha", ficha);
        cJSON_AddBoolToObject(o, "gravar", ped.gravar);
        cJSON_AddBoolToObject(o, "sempre", ped.sempre);
    }
    ped.ativo = false;
    pthread_mutex_unlock(&trava);
    responde(c, 200, o);
}

static void atender(Con *c) {
    char l[4200], *a, *b;
    c->tam = -1;
    if (!linha(c, l, sizeof l) || !(a = strchr(l, ' ')) || !(b = strchr(a + 1, ' ')) || a - l > 7 || b - a > 4090) return;
    *a = *b = 0;
    strcpy(c->metodo, l); strcpy(c->alvo, a + 1);
    for (int i = 0; ; i++) {
        if (i > 60 || !linha(c, l, sizeof l)) return;
        if (!*l) break;
        if (!(a = strchr(l, ':'))) continue;
        *a++ = 0;
        while (*a == ' ') a++;
        if (!strcasecmp(l, "authorization")) snprintf(c->auth, sizeof c->auth, "%s", a);
        else if (!strcasecmp(l, "range")) snprintf(c->faixa, sizeof c->faixa, "%s", a);
        else if (!strcasecmp(l, "transfer-encoding")) return erro(c, 411, "faltou o tamanho");
        else if (!strcasecmp(l, "content-length")) { char *e; c->tam = strtoll(a, &e, 10); if (e == a || *e || c->tam < 0) return erro(c, 400, "pedido inválido"); }
    }
    size_t n = strcspn(c->alvo, "?");
    char q[32], nome[132];
    bool g = false, get = !strcmp(c->metodo, "GET");
    snprintf(q, sizeof q, "%.*s", (int)n, c->alvo);
    if (get && !strcmp(q, "/info")) responde(c, 200, cartao());
    else if (!strcmp(c->metodo, "POST") && !strcmp(q, "/pedir")) pedir(c);
    else if (get && !strcmp(q, "/lista")) { if (!quem(c, false, nome, &g)) listar(c, g); }
    else if ((get || !strcmp(c->metodo, "HEAD")) && !strcmp(q, "/arq")) { if (!quem(c, false, nome, &g)) mandar_arquivo(c); }
    else if (!strcmp(c->metodo, "PUT") && !strcmp(q, "/arq")) { if (!quem(c, true, nome, &g)) receber(c, nome); }
    else if (!strcmp(c->metodo, "POST") && !strcmp(q, "/pasta")) { if (!quem(c, true, nome, &g)) nova_pasta(c); }
    else erro(c, 404, "não encontrado");
}

static void prazo(int s, int segundos) {
    struct timeval t = {segundos, 0};
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof t);
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &t, sizeof t);
}

/* Configuração e chave próprias de cada conexão: o mbedtls guarda contas prontas dentro da chave, sem trava. */
static bool preparar(Con *c) {
    /* ChaCha20 primeiro: sem as instruções de AES, é várias vezes mais rápido no processador do console */
    static const int cifras[] = {MBEDTLS_TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256, MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
                                 MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384, 0};
    if (mbedtls_ssl_config_defaults(&c->conf, MBEDTLS_SSL_IS_SERVER, MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT)
        || mbedtls_pk_parse_key(&c->chave, chave_der, chave_n, NULL, 0) || mbedtls_ssl_conf_own_cert(&c->conf, &cert, &c->chave)) return false;
    mbedtls_ssl_conf_ciphersuites(&c->conf, cifras);
    mbedtls_ssl_conf_min_version(&c->conf, MBEDTLS_SSL_MAJOR_VERSION_3, MBEDTLS_SSL_MINOR_VERSION_3);
    mbedtls_ssl_conf_rng(&c->conf, sorteio, NULL);
    return !mbedtls_ssl_setup(&c->ssl, &c->conf);
}

static void *conexao(void *x) {
    Con *c = x;
    prazo(c->s, 10);
    mbedtls_ssl_init(&c->ssl); mbedtls_ssl_config_init(&c->conf); mbedtls_pk_init(&c->chave);
    if (preparar(c)) {
        mbedtls_ssl_set_bio(&c->ssl, c, bio_manda, bio_recebe, NULL);
        if (!mbedtls_ssl_handshake(&c->ssl)) {
            prazo(c->s, 60);
            atender(c);
            if (!c->caiu) mbedtls_ssl_close_notify(&c->ssl);
        }
    }
    mbedtls_ssl_free(&c->ssl); mbedtls_ssl_config_free(&c->conf); mbedtls_pk_free(&c->chave);
    shutdown(c->s, SHUT_WR);
    /* fechar com bytes por ler faz o outro lado perder a resposta (um envio recusado, por exemplo) */
    prazo(c->s, 1);
    for (int i = 0; i < 64 && recv(c->s, c->b, sizeof c->b, 0) > 0; i++) {}
    close(c->s);
    free(c);
    pthread_mutex_lock(&trava); sit.conexoes--; pthread_mutex_unlock(&trava);
    return NULL;
}

static bool rede_local(uint32_t ip) {
    ip = ntohl(ip);
    return ip >> 24 == 10 || ip >> 24 == 127 || ip >> 20 == 0xAC1 || ip >> 16 == 0xC0A8 || ip >> 16 == 0xA9FE;
}

static int abrir(int tipo) {
    int s = socket(AF_INET, tipo, 0), um = 1;
    if (s < 0) return -1;
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(porta), .sin_addr.s_addr = htonl(INADDR_ANY)};
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &um, sizeof um);
    if (tipo == SOCK_DGRAM) setsockopt(s, SOL_SOCKET, SO_BROADCAST, &um, sizeof um);
    if (bind(s, (void *)&a, sizeof a) || (tipo == SOCK_STREAM && listen(s, 16))) { close(s); return -1; }
    return s;
}

/* Espera até 1 s por algo em `s`: 1 = chegou, 0 = nada, -1 = o soquete não serve mais. Trocar de endereço também conta:
   depois de dormir, o Switch pode deixar um soquete que não reclama e nunca mais recebe nada. */
static int esperar(int s, uint32_t *ip) {
    struct pollfd f = {.fd = s, .events = POLLIN};
    int r = poll(&f, 1, 1000);
    uint32_t agora = plat_ip();
    if (agora && agora != *ip) { bool mudou = *ip != 0; *ip = agora; if (mudou) return -1; }
    if (r < 0) return errno == EINTR ? 0 : -1;
    return !r ? 0 : f.revents & POLLIN ? 1 : -1;
}

static void dormir(double seg) { for (double t = plat_agora() + seg; !sair && plat_agora() < t; ) usleep(50 * 1000); }

/* O Switch fecha os soquetes ao dormir ou perder o Wi-Fi: qualquer erro estranho reabre tudo. */
static void *ouvir_tcp(void *x) {
    (void)x;
    int s = -1;
    uint32_t ip = 0;
    while (!sair) {
        if (s < 0) {
            s = abrir(SOCK_STREAM);
            pthread_mutex_lock(&trava);
            sit.no_ar = s >= 0;
            snprintf(sit.erro, sizeof sit.erro, "%s", s >= 0 ? "" : errno == EADDRINUSE ? "Outro programa está usando a porta do Simba Remoto" : "Sem rede");
            pthread_mutex_unlock(&trava);
            if (s < 0) { dormir(2); continue; }
        }
        /* lotado: quem chega espera na fila do sistema, em vez de ser recusado */
        pthread_mutex_lock(&trava);
        bool cabe = sit.conexoes < MAX_CON;
        pthread_mutex_unlock(&trava);
        if (!cabe) { usleep(20 * 1000); continue; }
        int e = esperar(s, &ip);
        if (!e) continue;
        struct sockaddr_in a; socklen_t n = sizeof a;
        int k = e < 0 ? -1 : accept(s, (void *)&a, &n);
        if (k < 0) {
            if (e > 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR || errno == ECONNABORTED)) continue;
            close(s); s = -1; dormir(1);
            continue;
        }
        pthread_mutex_lock(&trava);
        sit.conexoes++;
        pthread_mutex_unlock(&trava);
        Con *c = rede_local(a.sin_addr.s_addr) ? calloc(1, sizeof *c) : NULL;
        pthread_t f; pthread_attr_t at;
        pthread_attr_init(&at);
        pthread_attr_setstacksize(&at, 256 * 1024);
        pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
        if (c) { c->s = k; snprintf(c->ip, sizeof c->ip, "%s", inet_ntoa(a.sin_addr)); }
        if (!c || pthread_create(&f, &at, conexao, c)) {
            close(k); free(c);
            pthread_mutex_lock(&trava); sit.conexoes--; pthread_mutex_unlock(&trava);
        }
        pthread_attr_destroy(&at);
    }
    if (s >= 0) close(s);
    return NULL;
}

static void anunciar(int s, struct sockaddr_in *para, bool tchau) {
    cJSON *o = tchau ? cJSON_CreateObject() : cartao();
    if (tchau) { cJSON_AddStringToObject(o, "id", meu_id); cJSON_AddNumberToObject(o, "tchau", 1); }
    char b[1024] = "SRF1";
    if (cJSON_PrintPreallocated(o, b + 4, sizeof b - 4, false)) {
        uint32_t alvos[8];
        int n = para ? 1 : plat_difusoes(alvos, 8);
        for (int i = 0; i < n; i++) {
            struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(PORTA_PADRAO)};
            if (para) a = *para; else a.sin_addr.s_addr = alvos[i];
            sendto(s, b, strlen(b), 0, (void *)&a, sizeof a);
        }
    }
    cJSON_Delete(o);
}

static void *ouvir_udp(void *x) {
    (void)x;
    int s = -1, vezes = 0;
    uint32_t ip = 0;
    double proximo = 0;
    while (!sair) {
        if (s < 0 && (s = abrir(SOCK_DGRAM)) < 0) { dormir(2); continue; }
        if (plat_agora() >= proximo) { anunciar(s, NULL, false); proximo = plat_agora() + (vezes++ < 3 ? 1 : 20); }
        int e = esperar(s, &ip);
        if (!e) continue;
        char b[2048]; struct sockaddr_in a; socklen_t n = sizeof a;
        ssize_t r = e < 0 ? -1 : recvfrom(s, b, sizeof b, 0, (void *)&a, &n);
        if (r >= 4 && !memcmp(b, "SRFQ", 4) && rede_local(a.sin_addr.s_addr)) anunciar(s, &a, false);
        else if (e < 0 || (r < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR && errno != ECONNREFUSED)) { close(s); s = -1; vezes = 0; proximo = 0; dormir(1); }
    }
    if (s >= 0) { anunciar(s, NULL, true); close(s); }
    return NULL;
}

/* ───────────── para a tela */
/* Com emuMMC, as capturas ficam na pasta "Nintendo" do próprio emuMMC (nintendo_path em emummc.ini). */
static void achar_album(void) {
    static char onde[200];
    char c[480], l[256], v[160] = "";
    int ligado = 0;
    snprintf(c, sizeof c, "%s/emuMMC/emummc.ini", raiz);
    FILE *f = fopen(c, "r");
    if (!f) return;
    while (fgets(l, sizeof l, f)) { sscanf(l, " enabled = %d", &ligado); sscanf(l, " nintendo_path = %159[^\r\n]", v); }
    fclose(f);
    if (!ligado || !*v || strstr(v, "..")) return;
    snprintf(onde, sizeof onde, "%s%s/Album", *v == '/' ? "" : "/", v);
    snprintf(c, sizeof c, "%s%s", raiz, onde);
    if (eh_pasta(c)) PASTAS[0].onde = onde;
}

bool nucleo_iniciar(const char *r, const char *nome, int p) {
    char c[400];
    snprintf(raiz, sizeof raiz, "%s", r);
    snprintf(c, sizeof c, "%s/config", raiz); mkdir(c, 0777);
    snprintf(base, sizeof base, "%s/config/simba-remoto", raiz); mkdir(base, 0777);
    snprintf(c, sizeof c, "%s/Simba Remoto", raiz); mkdir(c, 0777);
    limpo(meu_nome, sizeof meu_nome, nome, 40);
    porta = p; sair = false;
    achar_album();
    size_t n;
    char *b = ler_guardado("estado.json", &n);
    estado = b ? cJSON_Parse(b) : NULL;
    free(b);
    if (!cJSON_IsObject(estado)) { cJSON_Delete(estado); estado = cJSON_CreateObject(); }
    if (!cJSON_IsObject(cJSON_GetObjectItemCaseSensitive(estado, "pastas"))) { cJSON_DeleteItemFromObject(estado, "pastas"); cJSON_AddObjectToObject(estado, "pastas"); }
    if (!cJSON_IsObject(cJSON_GetObjectItemCaseSensitive(estado, "liberados"))) { cJSON_DeleteItemFromObject(estado, "liberados"); cJSON_AddObjectToObject(estado, "liberados"); }
    mbedtls_x509_crt_init(&cert); mbedtls_pk_init(&chave);
    if (!identidade()) return false;
    return !pthread_create(&fio_tcp, NULL, ouvir_tcp, NULL) && !pthread_create(&fio_udp, NULL, ouvir_udp, NULL);
}

void nucleo_parar(void) {
    sair = true;
    pthread_join(fio_tcp, NULL);
    pthread_join(fio_udp, NULL);
    for (int i = 0; i < 100; i++) {              /* conexões terminando (os soquetes têm prazo) */
        pthread_mutex_lock(&trava); int n = sit.conexoes; pthread_mutex_unlock(&trava);
        if (!n) break;
        usleep(50 * 1000);
    }
}

const char *nucleo_id(void) { return meu_id; }

Situacao nucleo_situacao(void) { pthread_mutex_lock(&trava); Situacao s = sit; pthread_mutex_unlock(&trava); return s; }

bool nucleo_pedido(Pedido *p) {
    pthread_mutex_lock(&trava);
    bool sim = ped.ativo && !ped.respondido && plat_agora() < ped.p.ate;
    if (sim) *p = ped.p;
    pthread_mutex_unlock(&trava);
    return sim;
}

void nucleo_responder(bool aceito, bool gravar, bool sempre) {
    pthread_mutex_lock(&trava);
    if (ped.ativo && !ped.respondido) { ped.aceito = aceito; ped.gravar = gravar; ped.sempre = sempre; ped.respondido = true; }
    pthread_mutex_unlock(&trava);
}

int nucleo_liberados(Liberado *l, int max) {
    int n = 0;
    const cJSON *v;
    pthread_mutex_lock(&trava);
    cJSON_ArrayForEach(v, cJSON_GetObjectItemCaseSensitive(estado, "liberados")) {
        if (n == max) break;
        snprintf(l[n].chave, sizeof l[n].chave, "%s", v->string);
        limpo(l[n].nome, sizeof l[n].nome, txt(v, "nome"), 40);
        limpo(l[n].so, sizeof l[n].so, txt(v, "so"), 10);
        l[n++].gravar = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(v, "gravar"));
    }
    pthread_mutex_unlock(&trava);
    return n;
}

void nucleo_tirar(const char *k) {
    pthread_mutex_lock(&trava);
    cJSON_DeleteItemFromObjectCaseSensitive(cJSON_GetObjectItemCaseSensitive(estado, "liberados"), k);
    salvar();
    pthread_mutex_unlock(&trava);
}

int nucleo_pastas(Pasta *p) {
    char d[CAMINHO];
    for (int i = 0; i < MAX_PASTAS; i++) {
        onde_fica(i, d, sizeof d);
        snprintf(p[i].nome, sizeof p[i].nome, "%s", PASTAS[i].nome);
        p[i].existe = eh_pasta(d);
        pthread_mutex_lock(&trava); p[i].ligada = pasta_ligada(i); pthread_mutex_unlock(&trava);
    }
    return MAX_PASTAS;
}

void nucleo_ligar_pasta(int i, bool sim) {
    pthread_mutex_lock(&trava);
    cJSON *o = cJSON_GetObjectItemCaseSensitive(estado, "pastas");
    cJSON_DeleteItemFromObjectCaseSensitive(o, PASTAS[i].nome);
    cJSON_AddBoolToObject(o, PASTAS[i].nome, sim);
    salvar();
    pthread_mutex_unlock(&trava);
}
