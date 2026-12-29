# Protocolo Simba Remoto v1 (+ aceite v2)

## Chaves
```
mestre = PBKDF2-HMAC-SHA256(senha = 9 dígitos ASCII, sal = "simba-remoto/v1", 20000 iterações, 64 bytes)
semente Ed25519 = mestre[0:32]      → chave pública K (endereço na DHT)
chave AEAD      = mestre[32:64]     → ChaCha20-Poly1305 (IETF, nonce 12)
ident_lan       = SHA256(chave AEAD || "lan")[0:8]
```

## Mensagem selada
```
texto  = JSON(cabeçalho) || "\n" || SDP
comp   = zlib (formato zlib, nível 9) com dicionário predefinido (sinal.py: DICIONARIO)
selado = nonce(12) || ChaCha20-Poly1305(comp, aad = "simba-remoto/1")   (cifra || tag 16)
```
Cabeçalho: `{"v":1, "t":"oferta"|"resposta"|"recusa", "sid":hex16, "ts":unix, "nome":str, "motivo"?:str}`

O **celular faz a oferta** (vídeo recvonly + canal de dados `controle`), já com todos os candidatos
(sem trickle), e envia uma cópia enxuta: só H264/VP8, sem rtx/red/fec, sem extmaps (exceto mid),
sem candidatos TCP. O PC responde com todos os candidatos e mais os de UPnP.

## Rede local
UDP porta 21118, broadcast. Pacote = `"SRM1" || ident_lan || selado`. O PC responde por unicast para a origem.

## DHT (BEP 44, itens mutáveis com sal)
- celular → PC: sal `c0`..`c3`; PC → celular: sal `h0`..`h3`
- valor de cada item = `índice(1) || total(1) || id_msg(8) || pedaço(≤900)` (em geral um pedaço só: ~700 bytes)
- `seq` = milissegundos Unix; assinatura sobre `4:salt<sal>3:seqi<seq>e1:v<v>`
- o nó roda em modo somente-leitura (`"ro":1`) e guarda os nós vistos para não depender dos iniciais
- o PC sonda `c0` a cada 0,5 s nos nós já localizados e ignora ofertas com mais de 40 s
- sal `e0` (só o PC grava, a cada 4 min): `selar({t:"end", ts, a:[[ip,porta]…], n:[[ip,porta]…]}, "")`.
  `a` = IPv6 globais e IPv4 da rede do PC (porta 21118); `n` = nós da DHT onde o PC sonda `c0`.
  Quem conecta lê o `e0` (o app guarda o último por código), manda o pedido direto para `a` e grava
  `c0..` também nos nós `n` (token pedido com `get` neles): o PC vê o pedido em < 1 s mesmo de outra
  rede, sem esperar a busca na DHT (~7 s).
- campo `nh` da oferta (base64 de 6 bytes por nó IPv4+porta): nós onde o celular lê `h0`; o PC grava a
  resposta neles também.

## Aceite com nome e foto (v2, desde 1.13)
A oferta leva `v2:1`, `so` (windows|simba|linux|android), `ap` (nome do aparelho) e `nome` (nome da
pessoa). Um PC v2 responde já, com `aguardar:1` (e `senha:1` se aceita senha), e a decisão vem pelo
canal cifrado — nada de tela nem de entrada passa antes do aceite:
1. ao abrir o canal, quem conecta manda `ola{perfil:{nome,so,ap,foto}}` (foto = PNG/JPEG base64, 96 px,
   ≤ 200 KB) e o PC manda `dono{nome,so,ap,foto,pc}` (a conta do dono do computador);
2. o PC mostra o pedido (foto, nome, aparelho, "controlar mouse e teclado", "sempre aceitar");
3. aceito: `tela{w,h,nome,controle}`, `ficha{id,k}` e, se "sempre aceitar", `aparelho{id,k}`;
   recusado: `recusa{motivo}`.

"Sempre aceitar": quem conecta guarda `aparelho{id,k}` por código e manda nas próximas ofertas
`aparelho_id` + `prova_aparelho` = HMAC(k, sid|fingerprint DTLS) (mesma prova da senha); o PC entra sem
perguntar. PCs antigos ignoram os campos novos. O código de verificação de 6 dígitos foi removido.

## Canal de dados `controle` (JSON)
- celular → PC: `mover{x,y}` (0..1), `botao{b: esq|dir|meio, acao: clique|desce|sobe, x?, y?}`,
  `rolar{dx,dy}` (passos), `texto{s}`, `tecla{k, mods[]}`
  `ola{perfil}`; input só é aceito depois do aceite e com `controle`
- PC → celular: `tela{w,h,nome,controle}`, `dono{…}`, `ficha{id,k}`, `aparelho{id,k}`, `recusa{motivo}`,
  `fim{motivo}` (o dono desconectou), `pausado{v}` (o dono está mexendo no mouse: o PC ignora a
  entrada remota até ~1 s depois de o mouse local parar)

## Área de transferência, arquivos e som (desde 1.13.5)
Cada lado diz o que sabe fazer: `ola{perfil, rec:["clip","arq","som"]}` (quem conecta) e
`tela{…, rec:["clip","arq"(,"som")]}` (o PC). Sem `rec`, nada disso é usado (versões antigas seguem
funcionando).
- **Texto copiado:** `clip{s}` nos dois sentidos, pelo canal `controle`, só com `controle` liberado.
  O PC vigia a área de transferência (Linux: `wl-paste --watch`; Windows: número de sequência) só
  enquanto alguém que entende `clip` está conectado; o que já estava copiado antes da conexão e
  senhas de gerenciadores (`CLIPBOARD_STATE=sensitive`, `ExcludeClipboardContentFromMonitorProcessing`)
  não são enviados. O celular manda ao voltar de outro app (o Android só deixa ler com o app em
  primeiro plano) e pelo menu "Enviar texto copiado"; ao conectar, só se foi copiado há < 5 min.
- **Conversa e arquivos (1.13.6; `rec` "chat" no lugar do "arq" da 1.13.5):** no canal `controle`,
  `chat{id,s}` (texto) e `arq{id,nome,tam}` (oferta de arquivo), nos dois sentidos e também em sessão
  só de ver. Quem recebe decide e escolhe onde salvar, e responde `arq_resp{id,ok}` (quem enviou
  também manda `arq_resp{ok:false}` ao cancelar antes do aceite). Os bytes vão pelo canal de dados
  `arquivos`, **aberto pelo PC** logo depois do aceite e usado nos dois sentidos (na 1.13.5 o celular
  abria um canal próprio, que não chegava ao PC): `{"t":"ini","id","tam"}` → pedaços binários de
  16 KB → `{"t":"fim","id"}`; quem recebe confirma `{"t":"salvo","id"}` ou `{"t":"erro","id","motivo"}`;
  `{"t":"cancelar","id"}` vale dos dois lados. Os binários que chegam são sempre do arquivo que o
  outro lado está mandando (um por vez em cada sentido). A fila do canal fica abaixo de ~1 MB.
  O PC guarda a conversa por aparelho (`nome|ap`) enquanto o programa está aberto; o celular, por
  código, enquanto o app está aberto.
- **Som:** a oferta do celular tem `m=audio` só de recebimento (Opus; os candidatos dessa seção saem,
  ela vai no BUNDLE do vídeo). O PC Linux responde com uma faixa de áudio (monitor da saída padrão
  via PulseAudio/PipeWire, 48 kHz estéreo, 20 ms) que só leva som depois do aceite; `som{v}` liga e
  desliga. O PC Windows ainda não manda som (a seção fica `inactive`).

## Conexão viva e imagem (desde 1.13.7; `rec` "ping" em `tela`)
- `ping` → `pong` (celular → PC → celular): ao voltar do segundo plano (prazo 1,2 s) e quando os quadros
  param (2,5 s). Sem resposta, o celular reconecta.
- `chave` (celular → PC): pede um quadro completo; mandado depois de 1,2 s sem quadros novos.
- O som vai num stream próprio (`som-do-pc`): junto do vídeo, o Android atrasava a imagem para casar com ele.
- `pausado{v}`: só com movimento de mouse que não veio do próprio controle remoto (ver `detector.py`).

## Duas pessoas (desde 1.14.0)
- Vídeo a 60 quadros por segundo. Cada pessoa conectada tem o próprio codificador e o próprio ritmo
  (`ritmo.py`): a rede ruim de uma não muda a imagem da outra. Trocar o bitrate no codificador da placa
  força um quadro completo, por isso ele muda pouco. As retransmissões têm teto (1/4 da banda).

## Arquivos entre aparelhos da rede (desde 1.18.0)
Separado do acesso à tela: só na rede local (IPs privados), porta **21120**.
- **Achar (UDP, difusão):** `SRF1` + JSON `{id,n,s,p,v}` (nome, sistema, porta); `tchau:1` ao sair. `SRFQ` pergunta e a
  resposta vem direto a quem perguntou. O endereço de 9 dígitos não aparece aqui.
- **Identidade:** `id` = SHA-256 do certificado EC P-256 do aparelho, criado nele. Quem conecta (TLS) confere o certificado
  com o `id` antes de mandar qualquer coisa. No primeiro contato, quem garante é a pessoa que aceita o pedido na outra tela.
- **Permissão:** `POST /pedir {id,nome,so,ap,foto}` espera até 60 s e devolve `{ok,ficha,gravar,sempre}`. A ficha vai em
  `Authorization: Bearer`; quem deu a permissão guarda só o SHA-256 dela. Sem "nunca mais perguntar", vale 12 h. Um pedido
  por vez; depois de uma recusa, 20 s sem perguntar.
- **Arquivos:** `GET /info`, `GET /lista?c=`, `GET|HEAD /arq?c=` (com `Range`), `PUT /arq?c=&n=&resta=`, `POST /pasta {c,n}`.
  `c=~` é Downloads/Simba Remoto. Não existe apagar, renomear nem substituir (nome repetido vira "x (2)"). Itens ocultos não
  aparecem, e caminho ou atalho que saia das pastas escolhidas é recusado.
- **Prévias (desde 1.19.0, só o Android faz):** `GET /mini?c=&l=` devolve um JPEG de até `l` px (64–512) de foto, vídeo ou PDF.
  Com `Connection: keep-alive` a conexão fica aberta 20 s para a próxima. 404 = aparelho antigo; 415 = não dá para fazer.
- **Linux:** serviço `simba-remoto-arquivos`, com WebDAV só de leitura em 127.0.0.1 montado pelo rclone para o Explorador.
  **Windows:** Cloud Files API (`pasta_windows.py`). **Android:** serviço em primeiro plano (`RedeArquivos.kt`).
