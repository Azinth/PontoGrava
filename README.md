<p align="center">
  <img src="Resources/PontoGravaIcon.png" width="128" alt="Ícone do PontoGrava">
</p>

# PontoGrava

Aplicativo para macOS que grava reuniões no Mac ou em canais de voz do Discord e
gera `audio.wav` mais uma transcrição editável. A captura, o processamento e o
Whisper executam localmente por padrão; a OpenAI pode ser configurada como
provedor opcional de transcrição e resumos.

- Captura simultânea do áudio do sistema e do microfone.
- Gravação de canais do Discord com identificação dos participantes.
- Publicação opcional da transcrição e do resumo em um canal de texto correspondente.
- Soundwave e cronômetro em tempo real.
- Transcrição com WhisperKit local ou OpenAI e seleção de idioma.
- Resumo editável com Apple Intelligence local ou OpenAI.
- Aparência automática, clara ou escura.
- Histórico com reprodução, edição, retranscrição e acesso pelo Finder.
- Importação de arquivos de áudio já existentes.

## Interface

### Interface responsiva — v1.6.0

A interface usa tipografia do sistema, cores adaptadas aos temas claro e escuro e
controles que se reorganizam conforme o espaço disponível. A janela principal
abre em 1280 × 800 pt e suporta dimensões a partir de 640 × 560 pt.

- Abaixo de 900 pt, o botão **Reuniões** abre o histórico com busca.
- A faixa de gravação mantém **Parar e transcrever** sempre acessível.
- Os detalhes de captura aparecem ao lado em espaços amplos ou em uma folha com rolagem.
- O player adapta seus controles sem interromper a reprodução.
- Resumos abrem com Markdown formatado; transcrições permitem selecionar e copiar texto.
- **Editar**, **Concluir edição** e **Copiar texto** preservam os arquivos originais.
  Se o salvamento falhar, o rascunho permanece disponível para nova tentativa.
- Idioma, resumo automático e notificações ficam nos **Ajustes**, agora redimensionáveis.

<p align="center">
  <img src="docs/images/pontograva-light-wide.png" width="920" alt="Nova interface ampla no tema claro">
</p>

<p align="center">
  <img src="docs/images/pontograva-dark-compact.png" width="460" alt="Leitura e controles no layout compacto, tema escuro">
</p>

Também disponíveis: [layout amplo escuro](docs/images/pontograva-dark-wide.png) e
[edição no layout compacto claro](docs/images/pontograva-light-compact-editing.png).
As capturas usam reuniões fictícias.

### Barra de menus e painel flutuante

Os controles compartilham os estilos e estados da janela principal, com gravação,
cronômetro e ações compactas. A configuração inicial e os Ajustes permitem rolagem
para manter as ações acessíveis em janelas menores.

Ao iniciar uma gravação, o app se esconde e deixa uma barrinha flutuante sobre as
outras janelas, com a duração, o nível do áudio e os botões de pausar, parar,
abrir o app e minimizar para a barra de menus. A barrinha pode ser arrastada para
qualquer lugar da tela.

<p align="center">
  <img src="docs/images/pontograva-recording-bar-light.png" width="346" alt="Barrinha flutuante durante a gravação, tema claro">
</p>

<p align="center">
  <img src="docs/images/pontograva-recording-bar-paused-dark.png" width="346" alt="Barrinha flutuante com a gravação pausada, tema escuro">
</p>

Durante a gravação, o ponto e as barras ao lado acompanham o nível do áudio, como
no ícone do PontoGrava. Na pausa, a barrinha fica laranja e o tempo para de contar.
Se ela for minimizada, o botão de popup no menu da barra de menus a mostra de novo.

## Baixar e instalar

### Requisitos

- Mac com Apple Silicon.
- macOS 15 ou mais recente.
- Internet no primeiro uso para baixar o modelo Whisper.
- Para gerar resumos: macOS 26.1 ou mais recente com Apple Intelligence ativado.
- Para usar a OpenAI: internet, chave de API e saldo ou cota disponível na conta.
- Para gravar o Discord: Node.js 22.12 ou mais recente e FFmpeg.

Swift e Xcode **não são necessários** para instalar a versão pronta.

### Instalação

1. Abra a página de [releases](https://github.com/Azinth/PontoGrava/releases/latest).
2. Baixe `PontoGrava.app.zip` na seção **Assets**.
3. Abra o ZIP e arraste `PontoGrava.app` para a pasta **Aplicativos**.
4. Na primeira execução, clique com o botão direito no app e escolha **Abrir**.

O release atual usa assinatura local e ainda não é notarizado pela Apple. Se o
macOS bloquear a abertura, tente abrir o app uma vez e depois acesse **Ajustes do
Sistema → Privacidade e Segurança → Abrir Mesmo Assim**. Baixe o aplicativo
somente pela página oficial de releases deste repositório.

### Permissões do macOS

Na primeira gravação pelo Mac, autorize:

- **Microfone**, para capturar sua voz.
- **Gravação de Tela e Áudio do Sistema**, para capturar a reunião reproduzida no Mac.
- **Notificações** é opcional e serve para avisar quando a transcrição terminar.

As permissões podem ser revisadas em **Ajustes do Sistema → Privacidade e
Segurança**. Se alterar a permissão de áudio do sistema, feche e abra o
PontoGrava novamente.

## Gravar uma reunião no Mac

1. Abra o PontoGrava e selecione o modo **Mac**.
2. Escolha o microfone nos detalhes de captura e o idioma da transcrição nos **Ajustes**.
3. Clique em **Iniciar gravação**.
4. O app se esconde e deixa a barrinha flutuante. Use ⏸ para pausar quando
   necessário e ⏹ para parar e transcrever ao terminar.

O app combina sistema e microfone no mesmo WAV. As pausas são removidas do
áudio, da duração e dos timestamps da transcrição.

## Gerar resumos com IA

Depois da transcrição, abra a aba **Resumo** e clique em **Gerar resumo**. O
PontoGrava usa a versão editada de `transcricao.txt` e o provedor escolhido para
criar um `resumo.md` também editável. Português do Brasil (`pt_BR`) e inglês
(`en_US`) são selecionados conforme o idioma da transcrição.

Por padrão, o resumo registra **O que foi feito** por cada participante, **O que
foi definido** na reunião e **O que está pendente**, sem inventar decisões,
responsáveis ou prazos. Em **Ajustes → Inteligência Artificial → Resumo**, você
pode ativar e salvar instruções próprias para escolher outro formato ou foco; a
transcrição e o idioma são adicionados automaticamente ao prompt.

A geração automática fica desativada por padrão e pode ser ativada nas
configurações. Ela roda após uma transcrição bem-sucedida e nunca substitui um
resumo existente. O provedor local exige macOS 26.1 ou mais recente com o Apple
Intelligence ativado; a OpenAI pode ser usada nos sistemas suportados pelo app.

## Ajustar aparência e provedores de IA

Abra **PontoGrava → Ajustes** ou pressione `⌘,`:

- Em **Geral**, escolha **Sistema**, **Claro** ou **Escuro**. A opção Sistema
  acompanha automaticamente a aparência do macOS. A pasta de destino das
  gravações também pode ser alterada nessa seção.
- Em **Inteligência Artificial**, escolha separadamente o provedor da
  transcrição e do resumo e clique em **Salvar configurações**.
- Para usar a OpenAI, cole uma chave de API e clique em **Salvar chave** antes
  de aplicar o provedor. A chave fica no Chaves do macOS e não é gravada nas
  pastas das reuniões.

O provedor local continua sendo o padrão. Ao selecionar OpenAI para transcrição,
o app envia trechos temporários do áudio para a API. Ao selecionar OpenAI para
resumos, envia o texto da transcrição. O app não alterna silenciosamente entre
os provedores quando uma operação falha.

A versão instalada aparece no rodapé da barra lateral, junto ao acesso aos
Ajustes.

## Gravar um canal do Discord

O modo Discord usa um bot executado localmente. O bot fica visível no canal e
publica avisos de início e encerramento.

### Instalar os requisitos

Com o [Homebrew](https://brew.sh/) instalado, execute:

```bash
brew install node ffmpeg
```

O PontoGrava procura os executáveis em `/opt/homebrew/bin` e `/usr/local/bin`.

### Criar e conectar o bot

1. Crie uma aplicação no [Discord Developer Portal](https://discord.com/developers/applications).
2. Abra a seção **Bot**, crie o bot e copie o **Token**. A **Public Key** não funciona como token.
3. No PontoGrava, selecione **Discord**, cole o token e clique em **Salvar e conectar**.
4. Use o link de convite exibido pelo app para adicionar o bot ao servidor e autorizar os comandos `/start`, `/pause`, `/resume` e `/stop`.
5. Autorize as permissões **Ver canais**, **Conectar**, **Enviar mensagens**, **Anexar arquivos**, **Ler histórico de mensagens**, **Gerenciar canais** e **Gerenciar cargos**. Os membros também precisam poder **Usar comandos de aplicativos** no canal.
6. Escolha o servidor e o canal de voz e clique em **Gravar canal do Discord** ou use `/start` no chat integrado do canal de voz em que você está.
7. Durante a gravação, pause e retome pela barrinha flutuante ou com `/pause` e `/resume` no chat do canal.

Bots convidados por versões anteriores precisam ser autorizados novamente pelo
link exibido no PontoGrava para receber as novas permissões.

A gravação termina pelo botão do app, ao perder a conexão ou depois que o bot
fica sozinho por 60 segundos. Se o app for interrompido, ele oferece a
recuperação dos trechos locais na próxima abertura.

Qualquer membro com acesso ao chat do canal de voz pode usar `/start`, `/pause`,
`/resume` e `/stop`. O trecho pausado não entra no áudio nem na transcrição.
O PontoGrava aceita uma única gravação por vez; comandos enviados em outros
canais ou enquanto o app está ocupado são recusados de forma privada. O app
precisa permanecer aberto e conectado ao Discord no Mac para responder aos
comandos.

O provedor escolhido transcreve o `audio.wav` combinado. As faixas individuais
alinhadas são usadas somente para associar cada trecho ao participante registrado
no manifesto do Discord.

### Publicar transcrição e resumo no Discord

Em **Ajustes → Discord**, ative **Publicar reuniões automaticamente** para enviar
a transcrição ao terminar o processamento. O PontoGrava cria um canal de texto
com o prefixo `pontograva-` na mesma categoria da sala de voz. Por exemplo,
`Reunião 1` usa `pontograva-reuniao-1`. Reuniões seguintes da mesma sala são
publicadas nesse mesmo canal; outra sala recebe outro canal.

O canal de texto acompanha o nome, a categoria e as permissões específicas da
sala de voz. Quando o resumo fica pronto, a publicação existente é atualizada e
passa a incluir `transcricao.txt` e `resumo.md`. Com a automação desligada, use
**Publicar no Discord** na reunião; depois do primeiro envio, o botão muda para
**Publicado no Discord** e fica desativado. Uma edição salva na transcrição ou
no resumo é indicada como alteração pendente e reativa **Atualizar no Discord**.

## Arquivos e privacidade

Por padrão, cada reunião fica em uma subpasta de `~/Documents/PontoGrava`:

```text
Reuniao_2026-07-13_14-30-00/
├── audio.wav
├── transcricao.txt
└── resumo.md
```

Gravações do Discord também mantêm faixas individuais e um manifesto dentro da
subpasta oculta `.discord/`. Isso permite refazer a transcrição preservando os
nomes dos participantes.

- O modo local não envia áudio nem transcrição para provedores de IA externos.
- Quando OpenAI é selecionada, o áudio ou a transcrição correspondente é enviado diretamente para a API da OpenAI.
- O modelo WhisperKit é baixado no primeiro uso e depois executado localmente.
- As chaves da OpenAI e do Discord são armazenadas no **Chaves do macOS**, nunca nas pastas das reuniões.
- O repositório ignora gravações, transcrições, históricos e arquivos temporários.

O modo Discord naturalmente se conecta aos serviços do Discord durante a
reunião. O PontoGrava precisa permanecer aberto enquanto o bot estiver gravando.

## Solução de problemas

### O app não abre

Clique com o botão direito em `PontoGrava.app`, escolha **Abrir** e confirme. Se
a opção não aparecer, use **Ajustes do Sistema → Privacidade e Segurança → Abrir
Mesmo Assim**.

### O áudio do sistema não aparece

Confirme a permissão **Gravação de Tela e Áudio do Sistema**, feche o app por
completo e abra novamente.

### O Discord não conecta

- Use o token da seção **Bot**, não a Public Key ou o Application ID.
- Execute `brew install node ffmpeg` e reabra o PontoGrava.
- Confirme que o bot foi convidado para o servidor e pode ver o canal.
- Para publicar reuniões, autorize novamente o bot e confirme as permissões **Gerenciar canais** e **Gerenciar cargos**.

### O bot entra no canal, mas não grava

Confirme que existe outro participante falando, que o bot pode se conectar ao
canal e que o PontoGrava continua aberto. O indicador e a soundwave só reagem
quando o bot recebe áudio real.

### A primeira transcrição demora

Na primeira execução, o app baixa e prepara o modelo Whisper para Core ML. As
transcrições seguintes reutilizam o modelo local e tendem a iniciar mais rápido.

### O resumo local não está disponível

Confirme que o Mac usa macOS 26.1 ou mais recente e que o Apple Intelligence
está ativado e terminou de baixar o modelo. O PontoGrava também verifica se o
idioma da transcrição é compatível antes de gerar o resumo.

### A OpenAI recusou a transcrição ou o resumo

- Confira a chave em **PontoGrava → Ajustes → Inteligência Artificial**.
- Confirme que a conta da API possui saldo ou cota disponível.
- Verifique a conexão com a internet e tente novamente. O áudio ou a transcrição
  local permanece preservado quando a chamada falha.

Se o problema continuar, abra uma [issue](https://github.com/Azinth/PontoGrava/issues)
informando a versão do macOS, o modelo do Mac e a mensagem exibida pelo app. Não
anexe gravações, transcrições ou tokens.

## Servidor MCP

O diretório `mcp-server/` traz um servidor [MCP](https://modelcontextprotocol.io)
local (Node 22, transporte stdio) para que um assistente de IA consulte suas
reuniões. Ele não abre porta de rede e roda com as permissões do seu usuário.

1. No app, abra **Ajustes → MCP** e clique em **Gerar chave**. O servidor já vem dentro
   do `.app` (rodando do código-fonte, instale antes com `npm ci --prefix mcp-server`).
2. Marque se quer as ferramentas de escrita e use **Copiar comando do Claude Code**
   (ou **Copiar JSON** para o `.mcp.json`, ou **Copiar prompt para o agente** para
   configurar pelo chat). O caminho do servidor é preenchido sozinho. O comando já
   leva a chave:

```bash
claude mcp add pontograva -e PONTOGRAVA_MCP_KEY='pgmcp_…' -- node /caminho/para/mcp-server/src/index.js
```

Sem chave válida o servidor não sobe e, se a chave for revogada ou trocada no app,
recusa a próxima chamada mesmo com o cliente aberto. A chave fica no Chaves do macOS;
o app grava em `~/Library/Application Support/PontoGrava/mcp-key.json` só o SHA-256
dela (arquivo `600`).

### Agentes em outra máquina (HTTPS)

Para um agente que não roda neste Mac, use **Ajustes → MCP → Acesso remoto (HTTPS)**. Há dois
modos:

- **Túnel público (ngrok)**, padrão: funciona de qualquer rede, sem VPN e sem abrir porta no
  roteador, e a URL **não muda**, então o agente é configurado uma vez. Requer
  `brew install --cask ngrok` e uma conta grátis do ngrok: cole o **authtoken** (guardado no
  Chaves do macOS e passado ao ngrok só por variável de ambiente) e o **domínio grátis** da conta
  (ex.: `nome.ngrok-free.app`). O app sobe o servidor só em `127.0.0.1` (HTTP) e o ngrok nesse
  domínio, com certificado válido (o agente não instala certificado) e sem o painel local de
  inspeção. O ngrok termina o HTTPS, então o conteúdo lido pelo agente passa pela
  infraestrutura dele, e o plano grátis tem limite de tráfego. A URL é pública, mas só responde
  com a chave e limita tentativas pelo IP real (último item de `X-Forwarded-For`, aceito só nesse
  modo).
- **Rede local ou VPN**: HTTPS direto com certificado autoassinado, descrito abaixo.

O acesso remoto não substitui o local: um agente neste Mac (stdio) e um agente na nuvem (túnel)
podem usar o PontoGrava ao mesmo tempo, com a mesma chave. O stdio não abre porta, então não
disputa nada com o servidor remoto. Como o servidor remoto exige o app aberto, nesse período as
ferramentas de escrita do stdio ficam bloqueadas (elas só rodam com o app fechado); a leitura
funciona normalmente nos dois.

No modo rede:

1. Gere a chave, escolha a porta (padrão 8443) e o endereço (nome `.local` ou IP) e clique
   em **Ligar servidor**. O servidor só roda enquanto o PontoGrava estiver aberto e é
   encerrado junto com o app. Se estava ligado quando o app foi fechado, liga sozinho na
   próxima abertura (nos dois modos); **Desligar** desfaz isso.
2. Copie o **comando**, o **JSON** ou o **prompt para o agente remoto**. O prompt traz a URL,
   a chave, o certificado (público) e as instruções para o agente confiar nele sem desligar
   a verificação TLS (`NODE_EXTRA_CA_CERTS`) e conferir o SHA-256 exibido na aba.

O servidor usa um certificado autoassinado gerado no app (`openssl` do macOS), guardado em
`~/Library/Application Support/PontoGrava/mcp-tls/` (chave privada `600`). Se os endereços
do Mac mudarem, a aba avisa e é preciso **Regenerar certificado** e reconfigurar os clientes.

Segurança do acesso remoto:

- **Somente leitura**: as ferramentas de escrita nunca existem no HTTP, mesmo com
  `PONTOGRAVA_MCP_WRITE=1`.
- **Chave em toda requisição** (`Authorization: Bearer`), conferida contra o hash a cada
  chamada: revogar ou gerar nova chave bloqueia na hora. Após 10 falhas em um minuto o IP
  leva `429`.
- **TLS 1.2+**. Sem certificado o servidor só aceita escutar em `127.0.0.1`.
- Qualquer requisição com `Origin` é recusada (proteção contra DNS rebinding, como pede a
  spec MCP); corpo limitado a 1 MB, timeouts e no máximo 64 conexões.
- O servidor escuta em todas as interfaces: use em rede de confiança ou por VPN (por
  exemplo Tailscale) e **nunca** com redirecionamento de porta para a internet. O macOS
  pode perguntar se o `node` aceita conexões de entrada.
- O prompt e os botões de copiar contêm a chave: cole só em lugares de confiança. A
  área de transferência é limpa após 60 segundos.

Compatibilidade: clientes baseados em Node ou OpenSSL 3 (Claude Code, Python etc.) conectam
normalmente. O `curl` e o `openssl s_client` nativos do macOS (LibreSSL 3.3) falham no
handshake TLS 1.3 com este servidor ("decode error"); para testá-los, use `--tlsv1.2`.

Rodando sem o app: `PONTOGRAVA_TLS_CERT`, `PONTOGRAVA_TLS_KEY`, `PONTOGRAVA_MCP_HOST` e
`PONTOGRAVA_MCP_PORT` configuram `node mcp-server/src/http.js` (por exemplo com um
certificado de `tailscale cert`, que dispensa a confiança manual).

**Ferramentas de leitura** (sempre ativas): `list_meetings`, `get_meeting`,
`read_transcript`, `read_summary`, `search_meetings`, `list_weekly_reports`,
`read_weekly_report`. Transcrições e resumos também são expostos como resources
(`pontograva://meeting/{id}/transcript`, `.../summary`, `pontograva://reports/{name}`).

**Ferramentas de escrita** (`rename_meeting`, `trash_meeting`) só existem com
`PONTOGRAVA_MCP_WRITE=1` no `env`. Ambas simulam por padrão (`dry_run`), o
`trash_meeting` exige `confirm=true` e move para a Lixeira, e as duas se recusam
a rodar com o app aberto, porque ele regrava o `historico.json` e sobrescreveria
a alteração. O servidor guarda uma cópia do histórico em
`historico.json.mcp-backup` antes da primeira escrita.

| Variável | Padrão |
| --- | --- |
| `PONTOGRAVA_ROOT` | `~/Documents/PontoGrava` |
| `PONTOGRAVA_HISTORY` | `~/Library/Application Support/PontoGrava/historico.json` |
| `PONTOGRAVA_MCP_KEY` | chave gerada em Ajustes → MCP (obrigatória) |
| `PONTOGRAVA_MCP_WRITE` | desligado (`1` liga as ferramentas de escrita) |

**Modelo de segurança**

- A chave é de 256 bits, comparada em tempo constante com o hash. Ela impede que
  um cliente sem configuração leia as reuniões e permite revogar, mas não
  protege contra outro processo do mesmo usuário que consiga ler o Chaves.
- O cliente informa só o nome da reunião, nunca um caminho. O servidor recusa
  `..`, separadores e symlinks que saiam da pasta de reuniões.
- Só lê `transcricao.txt`, `resumo.md`, `reports-semanais/*.txt` e o nome de
  exibição dos participantes do manifesto do Discord. Nunca devolve áudio,
  trilhas, IDs de usuário/servidor do Discord, chaves do Keychain ou o
  `historico.json` bruto.
- Transcrições são fala não confiável: voltam dentro de um envelope marcado como
  dado, e o servidor nunca age a partir do conteúdo. Mantenha as ferramentas de
  escrita fora da lista de permissões automáticas do seu cliente.
- Cada resposta tem teto de tamanho e as buscas têm limite de tempo.
- Logs vão só para stderr, sem conteúdo de reuniões.

Teste: `npm test --prefix mcp-server`.

## Desenvolvimento

Para compilar o projeto são necessários Swift 6, Xcode 26 ou mais recente,
Node.js e FFmpeg.

```bash
git clone https://github.com/Azinth/PontoGrava.git
cd PontoGrava
npm ci --prefix DiscordBot
swift run PontoGrava
```

Gerar o bundle assinado localmente:

```bash
./scripts/build-app.sh
open "outputs/PontoGrava.app"
```

Executar as verificações locais:

```bash
npm test --prefix DiscordBot
./scripts/test.sh
swift build
```

Pull requests executam os mesmos checks no GitHub Actions antes do merge.
