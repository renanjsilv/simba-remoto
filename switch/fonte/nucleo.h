/* Troca de arquivos do Simba Remoto no Nintendo Switch: o lado que recebe pedidos (ver PROTOCOLO.md, "Arquivos entre
   aparelhos da rede"; espelho de RedeArquivos.kt). Só C e POSIX, para ser testado também no Linux. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define PORTA_PADRAO 21120
#define MAX_PASTAS 4

typedef struct { char nome[132], ap[132], so[12], ip[20]; double ate; } Pedido;
typedef struct { char chave[65], nome[132], so[12]; bool gravar; } Liberado;
typedef struct { char nome[32]; bool ligada, existe; } Pasta;
typedef struct { bool no_ar; int conexoes; uint64_t enviados, recebidos; unsigned chegaram; char ultimo[256], de[132], erro[96]; } Situacao;

/* o que muda de um sistema para o outro (plataforma.c) */
void plat_aleatorio(void *b, size_t n);
double plat_agora(void);                         /* segundos, só para medir intervalos */
uint32_t plat_ip(void);                          /* o deste aparelho, em ordem de rede; 0 = sem rede ou não se sabe */
int plat_difusoes(uint32_t *alvos, int max);     /* endereços de difusão, em ordem de rede */

/* raiz: "sdmc:" no console. false = não conseguiu criar a identidade (cartão cheio ou protegido). */
bool nucleo_iniciar(const char *raiz, const char *nome, int porta);
void nucleo_parar(void);
const char *nucleo_id(void);
Situacao nucleo_situacao(void);

bool nucleo_pedido(Pedido *p);                   /* há alguém esperando resposta na tela? */
void nucleo_responder(bool aceito, bool gravar, bool sempre);
int nucleo_liberados(Liberado *l, int max);
void nucleo_tirar(const char *chave);
int nucleo_pastas(Pasta *p);
void nucleo_ligar_pasta(int i, bool sim);
