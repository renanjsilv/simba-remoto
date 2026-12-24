# Simba Remoto

Acesso remoto direto entre computadores e celulares, sem servidor e com criptografia de ponta a ponta. Funciona no Windows, no Android e no Linux (Simba OS). É só digitar o endereço de 9 dígitos.

## Baixar

- [Windows 10 e 11](https://github.com/renanjsilv/simba-remoto/releases/latest/download/SimbaRemoto.exe)
- [Android](https://github.com/renanjsilv/simba-remoto/releases/latest/download/Simba-Remoto.apk)
- Linux: já vem no [Simba OS](https://simba-os.pages.dev)

## Atualizações

As versões novas saem daqui. Cada lançamento traz um resumo assinado (Ed25519), e o programa recusa o que não tiver assinatura válida.

- **Windows:** baixa sozinho e troca quando ninguém está usando. Instalado em Arquivos de Programas, pede um clique, porque o Windows exige permissão de administrador.
- **Linux:** baixa sozinho e usa a versão nova na próxima abertura.
- **Android:** avisa ao abrir o app, baixa e abre o instalador do sistema.

## Pastas

- `pc/`: programa de Windows (Tk) e Linux (GTK 4), em Python
- `app/`: app de Android, em Flutter
- `windows/`: montagem do `.exe`
- `linux/`: lançador; o pacote completo fica no repositório [simba-os](https://github.com/renanjsilv/simba-os)
- `testes/`: prova da atualização
- `ferramentas/lancar`: publica uma versão

Como funciona por dentro: [PROTOCOLO.md](PROTOCOLO.md).
