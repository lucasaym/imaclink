<p align="center"><img src="docs/AppIcon.png" width="160" alt="Ícone do iMacLink"></p>

# iMacLink

> 🧟 Estilo Frankenstein: **seu MacBook é o cérebro**, **seu iMac é o corpo**.

Use um iMac antigo (5K ou outro) como **monitor externo com fio** de um Mac recente, no espírito de apps como RetinaRelay ou Luna Display. O teclado e o mouse do iMac também podem controlar o Mac: feche a tampa do MacBook e o iMac vira uma estação de trabalho completa.

Por Lucas Aymard · versão 0.5.1 · protótipo sem garantia · interface em 18 idiomas, inglês por padrão.

🇬🇧 [English](README.md) · 🇫🇷 [Français](README.fr.md) · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 [Español](README.es.md) · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 **Português** · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 [简体中文](README.zh-Hans.md)

## Recursos

- **Tela estendida ou espelhada**: uma tela virtual “iMac 5K” (2560×1440 @2x) no Mac, exibida em tela cheia no iMac. Posição (esquerda, direita, acima, abaixo) e nome da tela são personalizáveis.
- **Qualidade de imagem que se adapta**: BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps, escolhida automaticamente conforme o que a conexão aguenta, ou fixada manualmente. Só os blocos de 64×64 alterados são enviados.
- **Baixa latência**: a GPU do iMac lê os blocos BC7/BC1 como estão, sem nada a decodificar. O cursor não faz parte da imagem: sua posição é enviada a 250 Hz e o iMac desenha o próprio.
- **Som** do Mac nos alto-falantes do iMac, sem driver para instalar (captura Core Audio, macOS 14.2+), com o volume do Mac repassado.
- **Teclado e mouse do iMac → Mac**: ponteiro, cliques, rolagem suave do trackpad ou do Magic Mouse, teclado e teclas modificadoras.
- **Ajustes do iMac a partir do Mac**: brilho, repouso, som, abertura ao iniciar sessão, ajustes de energia recomendados… sem teclado no iMac.
- **Energia**, como caffeinate ou Amphetamine: manter o Mac acordado, manter a tela dele ligada, modo tampa fechada para MacBook (veja abaixo).
- **Reconexão confiável**: após o repouso, o Mac reconecta primeiro ao último endereço conhecido (cerca de 1 s) e depois via Bonjour; uma conexão meio morta é detectada em 4 s; o iMac pode ser despertado via Ethernet (Wake-on-LAN).
- **Cabo em primeiro lugar**: Thunderbolt Bridge ou Ethernet. O Wi-Fi nunca é confundido com um cabo e vem desativado por padrão.
- **18 idiomas**: 🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦 (da direita para a esquerda) 🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼. O iMac segue o idioma do Mac.
- **Diagnóstico**: estatísticas ao vivo, registros nos dois lados, exportação do diagnóstico com um clique.

## Como funciona

```
 Main Mac (Host)                                          iMac (Viewer)
 ───────────────                                          ─────────────
 Virtual display "iMac 5K" 2560×1440 @2x                  Full-screen window
        │ ScreenCaptureKit (BGRA 5120×2880)                      ▲
        ▼                                                        │ Metal: BC7/BC1 read as-is
 Quality rung chosen automatically:                              │ by the GPU, HEVC decoded in hardware
   BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps            │
        │ 64×64 tile diff + LZ4 (BC)                             │
        ▼                                                        │
 TCP over Thunderbolt Bridge / Ethernet ────────────────────────►┘
 Separate control channel: cursor 250 Hz, ping 60 Hz, sound, volume, display sleep,
 iMac settings driven from the Mac, iMac keyboard and mouse → Mac
```

A cada segundo, o Mac verifica se a conexão dá conta (quadros perdidos, tempo de ida e volta). Ele desce um degrau quando aperta e volta a subir quando o degrau de cima cabe na banda medida, com uma pausa para não ficar subindo e descendo. Um degrau que se manteve por 30 s é lembrado para aquela conexão e reutilizado na próxima vez.

## Instalação

1. Baixe **iMacLink-x.y.z.dmg** da [versão mais recente](https://github.com/lucasaym/imaclink/releases/latest) e abra-o.
2. No Mac principal, arraste **iMacLink Host** para Aplicativos. No iMac, arraste **iMacLink Viewer** para Aplicativos.
3. Ligue os dois Macs com um cabo Thunderbolt ou Ethernet e abra os dois apps.

**Primeira abertura.** Os apps ainda não são notarizados pela Apple, então o macOS bloqueia cada um uma vez:
- macOS 15 Sequoia ou posterior: abra o app, feche a mensagem, vá em *Ajustes do Sistema › Privacidade e Segurança* e clique em **Abrir Mesmo Assim**.
- macOS 14 ou anterior (o iMac, por exemplo): clique no app com a tecla Control pressionada, escolha *Abrir* e depois *Abrir* de novo.

**Permissões no Mac.** Permita a *Gravação de Tela* quando o macOS pedir e reabra o iMacLink Host. Para o som, o macOS também pede para gravar o áudio do sistema. Para controlar o Mac com o teclado e o mouse do iMac: *Acessibilidade*. O painel mostra o que falta, com um botão para o ajuste certo.

| | Mac principal (iMacLink Host) | iMac (iMacLink Viewer) |
|---|---|---|
| Hardware | Mac com Apple silicon | iMac Intel (desenvolvido e testado em um 5K de 2015, iMac17,1) |
| macOS | 13 Ventura ou posterior (14.2+ para o som) | 12.3 Monterey ou posterior |

## Cabeamento

| Conexão | Banda útil | Resultado |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s | BC7 a 60 fps em 5K nativo. Um iMac de 2015 tem Thunderbolt 2: adaptador Apple de Thunderbolt 3 (USB-C) para Thunderbolt 2 + cabo Thunderbolt 2 |
| **Ethernet gigabit**, direto | 1 Gbit/s | BC7 na mesa, BC1 ou HEVC quando há muito movimento |
| Wi-Fi | variável | desativado por padrão nos dois lados |

Com um cabo direto, o macOS atribui endereços 169.254.x.x e o Bonjour encontra o iMac sozinho. Se a descoberta falhar:

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Configuração recomendada do iMac

1. Painel do Mac › **iMac** (ou ⌘, no Viewer) → **Aplicar os ajustes de energia recomendados…** (senha digitada no iMac) e **Abrir o Viewer ao iniciar sessão**.
2. *Preferências do Sistema › Usuários e Grupos › Opções de Início de Sessão* → **início de sessão automático** (impossível com o FileVault ativado).
3. *Preferências do Sistema › Segurança e Privacidade › Geral* → desmarque **Solicitar senha** após o repouso ou o protetor de tela. Senão, ao despertar, a tela de bloqueio do iMac cobre a imagem do Mac.

## Modo tampa fechada (MacBook)

Ligado na tomada, um MacBook pode continuar acordado com a tampa fechada (o modo de tela fechada da Apple). **Na bateria, fechar a tampa sempre o coloca em repouso**, exceto com `pmset disablesleep 1`, que exige privilégios de administrador.

*Energia do Mac › Instalar autorização…* grava uma única vez `/etc/sudoers.d/imaclink` (verificado com `visudo`), limitado exatamente a estes dois comandos:

```
<seu-usuario> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

O modo tampa fechada só mantém o Mac acordado durante a transmissão. Ele se desliga sozinho 2 minutos depois que o iMac desconecta, abaixo de 20 % de bateria, com calor crítico e ao fechar o app; se o app travou, o repouso normal é restabelecido na abertura seguinte. *Remover autorização…* apaga a regra. Para restaurar tudo manualmente: `sudo pmset -a disablesleep 0`.

## Diagnóstico

- Registros: `~/Library/Logs/iMacLink/Host.log` (Mac) e `Viewer.log` (iMac).
- Painel do Host › Avançado › **Exportar diagnóstico…**: um zip na Mesa com os dois registros e um resumo.
- No iMac, a tecla **i** (ou ⌃⌥⌘I): estatísticas na tela (degrau, quadros por segundo, banda, tempo de processamento, buffer de áudio).

## Limitações

- É um protótipo, não testado em todas as configurações. Se algo não funcionar como esperado, abra uma issue com o zip de diagnóstico.
- A tela virtual usa uma API privada do CoreGraphics (`CGVirtualDisplay`), a mesma do DeskPad e do BetterDisplay. Uma atualização do macOS pode quebrá-la.
- O som exige macOS 14.2 no Mac. Sem microfone no sentido contrário.
- Teclado do iMac: ⌘Tab, Spotlight, Mission Control e os outros atalhos do sistema são capturados pelo iMac antes do Viewer. Os códigos de tecla são físicos: use o mesmo layout de teclado nos dois Macs.
- O Wake-on-LAN só funciona via Ethernet, com `womp 1` no iMac (incluído nos ajustes recomendados). O MacBook não pode ser despertado pelo iMac.
- No espelhamento, a imagem é esticada se as duas telas tiverem formatos diferentes.

## Desenvolvimento

Compilação a partir do código-fonte, versões e ferramentas de teste: veja o [README em inglês](README.md#development).

## Licença

MIT, veja [LICENSE](LICENSE). © 2026 Lucas Aymard.
