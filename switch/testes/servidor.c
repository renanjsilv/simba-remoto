/* o núcleo rodando no Linux, respondendo aos pedidos por um arquivo: "sim", "sempre", "ver", "nao" ou nada */
#include "../fonte/nucleo.h"
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
static volatile sig_atomic_t fim; static void parar(int s) { (void)s; fim = 1; }
int main(int c, char **v) {
    signal(SIGTERM, parar); signal(SIGPIPE, SIG_IGN);
    if (c < 4 || !nucleo_iniciar(v[1], "Switch da Sala", atoi(v[2]))) { puts("não iniciou"); return 1; }
    printf("%s\n", nucleo_id()); fflush(stdout);
    while (!fim) {
        Pedido p;
        if (nucleo_pedido(&p)) {
            char r[16] = ""; FILE *f = fopen(v[3], "r");
            if (f) { if (fscanf(f, "%15s", r) != 1) *r = 0; fclose(f); }
            if (*r) { printf("pedido de %s (%s, %s): %s\n", p.nome, p.ap, p.so, r); fflush(stdout); nucleo_responder(strcmp(r, "nao"), strcmp(r, "ver"), !strcmp(r, "sempre")); }
            if (!strcmp(r, "sempre")) { }
        }
        if (!access("tirar", F_OK)) { Liberado l[8]; int n = nucleo_liberados(l, 8); for (int i = 0; i < n; i++) nucleo_tirar(l[i].chave); unlink("tirar"); }
        if (!access("sem-cartao", F_OK)) { nucleo_ligar_pasta(2, false); unlink("sem-cartao"); }
        usleep(50000);
    }
    nucleo_parar();
    Situacao s = nucleo_situacao();
    printf("fim: %u chegaram, %d conexões\n", s.chegaram, s.conexoes);
    return 0;
}
