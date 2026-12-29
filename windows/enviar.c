/* SimbaEnviar.exe <id do aparelho> <arquivos…>: o botão direito do Explorador chama isto, que só deixa o pedido na
   pasta "enviar" ao lado para o Simba Remoto aberto cuidar. Existe porque o programa inteiro leva segundos para abrir.
   Sem biblioteca C. Compilar: windows/construir.sh */
typedef unsigned short wc; typedef unsigned int u32; typedef void *H;
#define API __declspec(dllimport)
API u32 GetModuleFileNameW(H, wc *, u32); API wc *GetCommandLineW(void); API u32 GetFileAttributesW(const wc *);
API H CreateFileW(const wc *, u32, u32, void *, u32, u32, H); API int WriteFile(H, const void *, u32, u32 *, void *);
API int CloseHandle(H); API int MoveFileW(const wc *, const wc *); API u32 GetCurrentProcessId(void);
API u32 GetTickCount(void); API void ExitProcess(u32); API int MessageBoxW(H, const wc *, const wc *, u32);

static wc dir[600], tmp[700], fim[700];
static wc *junta(wc *d, const wc *s) { while (*s) *d++ = *s++; *d = 0; return d; }
static wc *numero(wc *d, u32 n) { for (int i = 28; i >= 0; i -= 4) *d++ = L"0123456789abcdef"[(n >> i) & 15]; *d = 0; return d; }

void inicio(void) {
    u32 n = GetModuleFileNameW(0, dir, 560), k; H h; int ok = 0;
    while (n && dir[n - 1] != '\\') n--;
    dir[n] = 0;
    junta(junta(tmp, dir), L"local.json");                      /* só existe com o programa aberto */
    if (GetFileAttributesW(tmp) != 0xFFFFFFFF) {
        wc *p = junta(junta(tmp, dir), L"enviar\\"); p = numero(numero(p, GetTickCount()), GetCurrentProcessId());
        wc *f = junta(fim, tmp); junta(p, L".novo"); junta(f, L".txt");
        h = CreateFileW(tmp, 0x40000000, 0, 0, 2, 0, 0);
        if (h != (H)-1) {
            wc *c = GetCommandLineW(); u32 t = 0; while (c[t]) t++;
            ok = WriteFile(h, c, t * 2, &k, 0) && k == t * 2; CloseHandle(h);
            ok = ok && MoveFileW(tmp, fim);
        }
    }
    if (!ok) MessageBoxW(0, L"Abra o Simba Remoto e tente de novo.", L"Simba Remoto", 0x30);
    ExitProcess(!ok);
}
