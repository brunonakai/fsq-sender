# FSQ Sender

Hook de servidor DCS World para o [Flight Squad](https://flightsquad.net). Envia ao site o status do servidor, os
jogadores online e os eventos da partida (decolagem, abates, pouso, reabastecimento...), para o esquadrão ganhar horas
de voo, estatísticas e presença nas missões ATO sem ninguém digitar nada.

> Complemento do flightsquad.net. Só funciona com servidor cadastrado na página do seu esquadrão (o token do servidor
> sai de lá): 1 servidor no plano gratuito, mais com o **Squad Pro**. "Flight Squad" e os logos não estão cobertos pela licença MIT.

Idiomas: [English](README.md) · Português · [Español](README.es.md) · [Русский](README.ru.md)

## Instalar (recomendado): o menu de configuração

Abra o PowerShell no PC do servidor DCS e rode:

```powershell
irm https://flightsquad.net/fsq | iex

# ou, direto do GitHub:
irm https://raw.githubusercontent.com/brunonakai/fsq-sender/main/tools/fsq-setup.ps1 | iex
```

O menu (com cores e setas) acha as pastas `Saved Games\DCS*`, instala ou atualiza o hook, pede token, intervalo e
opções, mostra o status, verifica novas versões e desinstala. Fala português, inglês, espanhol e russo: usa sempre
o idioma do Windows. Ele nunca atualiza sozinho: você sempre confirma. Pode ler o script antes, é um
único arquivo de texto: [`tools/fsq-setup.ps1`](tools/fsq-setup.ps1).

## Instalar manualmente

1. Copie `hook/FlightSquadHook.lua` para `Saved Games\DCS\Scripts\Hooks\` (crie a pasta `Hooks` se não existir).
2. Copie `hook/FlightSquad.example.lua` para `Saved Games\DCS\Config\FlightSquad.lua` (a pasta é **Config**, não
   Scripts) e cole o token do servidor. O token aparece uma única vez: página do esquadrão > Servidores DCS >
   Gerenciar servidores > Adicionar.
3. Abra o servidor e uma missão multiplayer. Procure `FLIGHTSQUAD ... hook ativo` no `dcs.log`.
4. A página do esquadrão mostra o servidor **Online** em até 30 s.

Requisitos: Windows 10/11 (usa o `curl.exe` que já vem no Windows) e o token do servidor.

Use **um token por servidor** (botão Adicionar servidor): dois servidores com o mesmo token são recusados.

## Configuração (`Config\FlightSquad.lua`)

| Chave | Padrão | Significado |
|---|---|---|
| `token` | - | Token do servidor (`fsq_...`). |
| `url` | URL de ingestão do site | Precisa ser `https`. |
| `interval` | `15` | Segundos entre envios (mínimo 10). |
| `skip_server_player` | `true` | Servidor dedicado: não conta o "jogador" do próprio servidor. |
| `hide_commands` | `true` | Os comandos `-fsq` (e os códigos de vínculo) não aparecem no chat público; `false` para mostrar. |
| `language` | `auto` | Opcional. Idioma das mensagens do chat no jogo: `auto` usa o idioma do perfil de cada piloto no site (inglês se não vinculado); `pt`, `en`, `es` ou `ru` força um idioma para todos. |
| `slot_lock` | `true` | Avançado, fora do menu. Em missão ATO do servidor, o piloto só entra na própria vaga; `false` desliga. |
| `slot_lock_exempt` | `{}` | UCIDs que sempre podem entrar em qualquer vaga. |
| `slot_kick` | `true` | Com a trava ligada, quem já está em uma vaga que não é a sua vai para espectador; `false` deixa onde está. |

## O que ele faz

- A cada `interval` segundos envia status, jogadores e eventos por HTTPS. Um auxiliar PowerShell escondido (aberto uma
  vez na carga da missão) faz o POST com `curl.exe`; o hook só grava arquivos, então a simulação nunca é travada.
- O hook só atua no DCS que hospeda o servidor: em um PC que é apenas cliente ele fica mudo.
- O piloto vincula a conta no chat do jogo: `-fsq link CODIGO`, `-fsq status`, `-fsq unlink`, `-fsq help`. O hook
  responde só a quem digitou. Ao entrar, mostra o vínculo sozinho.
  Com `hide_commands` ligado (padrão), os outros jogadores não veem os comandos `-fsq` no chat.
- **Bloqueio de vaga** (missões ATO): o piloto precisa ter feito check-in no site, vinculado a conta DCS e entrar na
  própria vaga. A vaga é reconhecida pelo campo **PILOT** da unidade no editor de missão (`MANILA 1-1`); o CALLSIGN não conta.
  Em aeronave com tripulação, cada um só entra na posição do seu check-in (piloto, segundo assento ou demais tripulantes).
  Combined Arms (veículos e comandante) também é travado: só UCIDs em `slot_lock_exempt` entram. Espectador nunca é bloqueado. Sem regras recentes, com erro ou site fora do ar,
  nada é bloqueado.
- Horas diurnas/noturnas (nascer e pôr do sol por mapa, aproximados), reabastecimento em voo, horas em Combined Arms
  e K/D com fogo amigo separado.
- Token e logs ficam no seu PC: `Config\FlightSquad.lua` e `Logs\FlightSquad\` (o token não vai em linha de comando).
- Linhas de log do hook: `dcs.log`, filtro `FLIGHTSQUAD`.

## Convivência com outros mods e scripts

Cada hook registra os próprios callbacks do DCS e este usa só variáveis locais, então normalmente convive com SRS,
Tacview, LotATC, DCSServerBot e outros. Vale saber:

- Se outra ferramenta também bloqueia vagas, qualquer uma pode barrar o piloto. Use `slot_lock = false` para deixar as
  vagas com a outra.
- Precisa de um processo PowerShell escondido; antivírus muito rígido que bloqueie PowerShell impede o envio (o hook
  registra um aviso).
- Adiciona um pequeno ouvinte no ambiente de scripts da missão para os contatos de reabastecimento. Não altera o
  `MissionScripting.lua`.

Ainda não testado junto com outros mods; relatos são bem-vindos nas issues.

## Segurança

O hook nunca altera a partida e nunca derruba o servidor: toda chamada é protegida. O que falha é registrado e
ignorado. Não há atualização automática de propósito: código que roda dentro do seu servidor só deve mudar quando
você decidir.

## Licença

MIT, veja [LICENSE](LICENSE).
