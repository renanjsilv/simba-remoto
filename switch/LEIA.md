# Simba Remoto para Nintendo Switch

O Switch (com homebrew) entra na rede de arquivos do Simba Remoto: aparece no Explorador do Simba OS, no Windows e no
celular, pede permissão na tela dele e deixa ver, copiar e enviar arquivos. Só o lado que recebe pedidos; não há tela remota.

- `make` gera `simba-remoto.nro` (devkitPro em `~/sdk/devkitpro`). Copiar para `/switch/simba-remoto/` no cartão SD.
- `make linux` gera a mesma tela no computador; `testes/arquivos.py` testa `fonte/nucleo.c` contra `pc/simba_remoto/rede.py`.
- O aparelho só fica visível com o programa aberto.
- A identidade e as permissões ficam em `/config/simba-remoto/` no cartão, pasta que nunca é mostrada aos outros.
- `simba-remoto.json` é o descritor para um pacote instalável (NSP), que ainda não é gerado.
