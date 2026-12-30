#include "nucleo.h"
#ifdef __SWITCH__
#include <arpa/inet.h>
#include <switch.h>
void plat_aleatorio(void *b, size_t n) { randomGet(b, n); }
double plat_agora(void) { return armTicksToNs(armGetSystemTick()) / 1e9; }
uint32_t plat_ip(void) { u32 ip = 0; return R_SUCCEEDED(nifmGetCurrentIpAddress(&ip)) ? ip : 0; }
int plat_difusoes(uint32_t *alvos, int max) {
    int n = 0;
    u32 ip = 0, masc = 0, gw, d1, d2;
    if (max > 0) alvos[n++] = 0xFFFFFFFF;
    if (n < max && R_SUCCEEDED(nifmGetCurrentIpConfigInfo(&ip, &masc, &gw, &d1, &d2)) && ip && masc) alvos[n++] = ip | ~masc;
    return n;
}
#else
#include <stdlib.h>
#include <arpa/inet.h>
#include <sys/random.h>
#include <time.h>
void plat_aleatorio(void *b, size_t n) { if (getrandom(b, n, 0) != (ssize_t)n) abort(); }
double plat_agora(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
uint32_t plat_ip(void) { const char *t = getenv("SIMBA_IP"); return t ? inet_addr(t) : 0; }
int plat_difusoes(uint32_t *alvos, int max) {
    const char *t = getenv("SIMBA_DIFUSAO");
    if (max > 0) alvos[0] = t ? inet_addr(t) : 0xFFFFFFFF;
    return max > 0;
}
#endif
