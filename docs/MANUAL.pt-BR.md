# Manual do FSQ Sender (versão 1.0.0)

> Versão 1.0.0, primeira versão pública estável.

## 1. O que é

Um script (hook) que roda dentro do DCS **do servidor** e envia ao [flightsquad.net](https://flightsquad.net) quem está
online e o que acontece na partida. O piloto não precisa instalar nada.

| Quem | Precisa do FSQ Sender? | O que faz |
|---|---|---|
| Host (servidor dedicado ou quem hospeda) | Sim, com um token | Instala, configura, atualiza, desinstala |
| Cliente (piloto) | Não | Digita comandos `-fsq` no chat e usa o site |
| Quem administra o esquadrão | Não | Cadastra servidores, gera tokens, recebe os avisos |

A partir da 0.2.16 o hook só age quando o PC é o host. Um PC que às vezes hospeda pode deixá-lo instalado. Na 0.2.15
e anteriores não: conectado em outro servidor, ele pode enviar os dados desse servidor com o seu token.

## 2. Host

### Requisitos

- Windows 10 ou 11.
- Servidor cadastrado na página do esquadrão: 1 no plano gratuito, mais com o **Squad Pro** (o limite depende do plano).
- Um token por servidor (Gerenciar servidores > Adicionar). O token aparece **uma única vez**.

### Instalar e configurar

No PowerShell do PC do servidor:

```powershell
irm https://flightsquad.net/fsq | iex
```

Opções do menu: 1 instalar/atualizar, 2 configurar, 3 ver status, 4 verificar atualizações, 5 desinstalar, 6 idioma.
Nada é atualizado sozinho. **Depois de instalar, atualizar ou configurar, reinicie o DCS.**

### Configuração (`Saved Games\DCS...\Config\FlightSquad.lua`)

| Chave | Padrão | Para que serve |
|---|---|---|
| `token` | - | Token deste servidor |
| `interval` | 15 | Segundos entre envios (mínimo 10) |
| `skip_server_player` | true | Não conta o "jogador" do servidor dedicado |
| `language` | auto | Opcional. `auto`: idioma do perfil de cada piloto no site (inglês se não vinculado); `pt`, `en`, `es` ou `ru` força um idioma para todos |
| `slot_lock` | true | Trava de vaga em missão ATO |
| `slot_lock_exempt` | {} | UCIDs que podem entrar em qualquer vaga |
| `slot_kick` | true | Com a trava ligada, tira para espectador quem está na vaga errada |

### Dois servidores no mesmo PC

Sem ajuste, os dois usam a mesma pasta `Saved Games` e um sobrescreve os arquivos do outro. Inicie cada um com a
própria pasta:

```powershell
DCS_server.exe -w DCS.server1
```

```powershell
DCS_server.exe -w DCS.server2
```

Cada pasta precisa de portas diferentes, hook instalado e token próprio.

## 3. Piloto

| Comando no chat | O que faz |
|---|---|
| `-fsq help` | Lista os comandos |
| `-fsq status` | Diz se sua conta DCS está vinculada, ou por que o servidor não está gravando |
| `-fsq link CODIGO` | Vincula. Gere o código em Configurações > FSQ Sender > Vincular conta DCS |
| `-fsq unlink` | Desfaz o vínculo desta conta DCS |

- O código tem 6 caracteres, vale **10 minutos** e só uma vez. Gerar outro cancela o anterior.
- Gerar um código não desfaz o vínculo atual. Usar o código em **outra** conta DCS passa o vínculo para ela.
- Uma conta DCS só pode estar ligada a um piloto. Se já estiver em outro, ele precisa usar `-fsq unlink` nela.
- Ao entrar no servidor, o aviso de vínculo aparece sozinho.
- Os comandos aparecem no chat para os outros jogadores.
- Sessões voadas antes do vínculo passam a contar para você quando vincula.

## 4. O que é registrado

Status do servidor (missão, mapa, pausa, versão do hook), jogadores (UCID, nome, lado, vaga, aeronave), decolagem,
pouso, abates, queda, ejeção, morte e reabastecimento em voo. Horas diurnas e noturnas são aproximadas.

## 5. Trava de vaga (missão ATO)

Vale para qualquer missão ATO em andamento naquele servidor.

| Vaga | Quem entra |
|---|---|
| Aeronave | Quem fez check-in, vinculou a conta DCS e escolhe a própria vaga |
| Combined Arms (veículos, comandante, JTAC) | Só UCIDs em `slot_lock_exempt` |
| Espectador | Qualquer um |

O hook reconhece a vaga pelo campo **PILOT** da unidade no editor de missão do DCS, que precisa ter o nome da vaga na ATO
(ex.: `MANILA 1-1`). Maiúsculas, espaços e hífens não importam. O CALLSIGN não conta: sem o PILOT certo, ninguém entra na
aeronave enquanto a trava estiver ligada.

Em aeronave com tripulação, cada um só entra na posição do seu check-in: piloto, segundo assento (copiloto, RIO, WSO...) ou
demais tripulantes. Do terceiro assento em diante as posições valem como um grupo só: um artilheiro pode pegar qualquer
uma das armas, mas não o lugar do piloto nem o do copiloto.

As vagas da ATO são de aeronave, então o check-in não libera Combined Arms. Se o site estiver fora do ar ou as regras
tiverem mais de 2 minutos, **ninguém é bloqueado**.

## 6. Avisos

| Aviso | Onde aparece | Quem vê |
|---|---|---|
| Vínculo da conta DCS | Chat do jogo, ao entrar | O próprio piloto |
| Versão desatualizada | Selo amarelo no card do servidor | Quem administra o esquadrão |
| Versão desatualizada * | Chat do jogo, ao entrar e no `-fsq status` | Quem administra o esquadrão e vinculou a conta DCS |
| Token em uso | Alerta no card (5 minutos) | Quem administra o esquadrão |
| Token em uso * | Sino do site | Quem cadastrou o servidor |
| Token antigo ou removido * | Sino do site; alerta no card se o token foi girado | Sino: quem cadastrou. Card: quem administra |

Os itens com * dependem da atualização do site. Não há e-mail nem push. Cada aviso no sino se repete no máximo a
cada 6 horas por servidor.

### Versão mais recente

Quando uma release é publicada no GitHub, o site atualiza sozinho a versão mais recente. Em Administração > Hook DCS
também dá para verificar na hora ou editar o valor.

## 7. O que pode dar errado

| Situação | O que acontece | O que fazer |
|---|---|---|
| Mesmo token em dois servidores | O primeiro fica com o token. O segundo é recusado, mostra `token_in_use` no log e tenta de novo a cada 60 s. Se o primeiro parar por 60 s, o segundo assume | Um token para cada servidor |
| Mesmo token e um deles com hook 0.2.14 ou anterior | A proteção não vale para o hook antigo: os dados se misturam ou se perdem sem aviso | Atualizar os dois e separar os tokens |
| Reiniciar o DCS | Pode aparecer `token_in_use` por até 1 minuto. O lote é guardado e reenviado | Esperar |
| Token errado, girado ou removido | `invalid_token`. Nada é registrado. Tenta de novo a cada 5 min | Gerar token, configurar, reiniciar |
| Token digitado errado | O site não sabe de qual servidor é: o servidor só aparece offline | Conferir o `dcs.log` |
| Esquadrão com mais servidores do que o plano permite (ex.: Squad Pro vencido) | Só os mais antigos gravam, até o limite do plano. Nos outros, `plan_required`: nada é registrado, e o piloto é avisado no chat ao entrar e no `-fsq status` | Remover o servidor antigo que não usa mais, ou assinar um plano Squad Pro maior |
| Site ou internet fora | Reenvia o lote e guarda até 400 eventos. Se o DCS fechar, o que não foi enviado se perde | Nada a fazer |
| Relógio do PC errado em mais de 10 min | Os envios são recusados | Acertar o relógio do Windows |
| Mais de 30 envios por minuto | O site recusa o excesso | Não usar o mesmo token em vários PCs |
| Antivírus bloqueia o PowerShell oculto | Nada é enviado | Liberar |
| Outro mod também trava vagas | Qualquer um dos dois pode barrar o piloto | `slot_lock = false` |
| Token vazou | Quem o tiver pode enviar dados falsos | Girar o token no site |

## 8. Como diagnosticar

No PC do host, no PowerShell (ajuste o nome da pasta `DCS...`):

```powershell
Select-String -Path "$env:USERPROFILE\Saved Games\DCS.dcs_serverrelease\Logs\dcs.log" -Pattern "FLIGHTSQUAD" | Select-Object -Last 30
```

- `hook ativo`: carregou. Mostra a versão.
- `invalid_token`, `plan_required`, `token_in_use`: ver a tabela acima.
- `hook desativado`: falta o arquivo de configuração ou o token é inválido.

Antes de colar um log em algum lugar, confira que não há token nele.
