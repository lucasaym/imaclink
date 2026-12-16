<p align="center"><img src="docs/AppIcon.png" width="160" alt="Icona di iMacLink"></p>

# iMacLink

> 🧟 Stile Frankenstein: **il tuo MacBook è il cervello**, **il tuo iMac è il corpo**.

Usa un vecchio iMac (5K o un altro) come **monitor esterno via cavo** per un Mac recente, sulla scia di app come RetinaRelay o Luna Display. Anche tastiera e mouse dell'iMac possono comandare il Mac: chiudi il MacBook e l'iMac diventa una vera postazione di lavoro.

Di Lucas Aymard · versione 0.5.1 · prototipo senza garanzia · interfaccia in 18 lingue, inglese predefinito.

🇬🇧 [English](README.md) · 🇫🇷 [Français](README.fr.md) · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 [Español](README.es.md) · 🇮🇹 **Italiano** · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 [简体中文](README.zh-Hans.md)

## Funzioni

- **Monitor esteso o duplicato**: uno schermo virtuale «iMac 5K» (2560×1440 @2x) sul Mac, mostrato a tutto schermo sull'iMac. Posizione (sinistra, destra, sopra, sotto) e nome dello schermo sono personalizzabili.
- **Qualità d'immagine che si adatta**: BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps, scelta automaticamente in base a ciò che il collegamento regge, o impostata a mano. Vengono inviati solo i riquadri 64×64 modificati.
- **Bassa latenza**: la GPU dell'iMac legge i blocchi BC7/BC1 così come sono, senza nulla da decodificare. Il puntatore non fa parte dell'immagine: la sua posizione viene inviata a 250 Hz e l'iMac disegna il proprio.
- **Audio** del Mac dagli altoparlanti dell'iMac, senza driver da installare (acquisizione Core Audio, macOS 14.2+), con il volume del Mac trasmesso.
- **Tastiera e mouse dell'iMac → Mac**: puntatore, clic, scorrimento fluido di trackpad o Magic Mouse, tastiera e tasti modificatori.
- **Impostazioni dell'iMac dal Mac**: luminosità, stop, audio, apertura al login, impostazioni energetiche consigliate… senza tastiera sull'iMac.
- **Energia**, come caffeinate o Amphetamine: tenere sveglio il Mac, tenere acceso il suo schermo, modalità coperchio chiuso per i MacBook (vedi sotto).
- **Riconnessione affidabile**: dopo lo stop, il Mac si ricollega prima all'ultimo indirizzo noto (circa 1 s), poi tramite Bonjour; una connessione mezza morta viene rilevata entro 4 s; l'iMac può essere riattivato via Ethernet (Wake-on-LAN).
- **Prima il cavo**: Thunderbolt Bridge o Ethernet. Il Wi-Fi non viene mai scambiato per un cavo ed è disattivato per impostazione predefinita.
- **18 lingue**: 🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦 (da destra a sinistra) 🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼. L'iMac segue la lingua del Mac.
- **Diagnostica**: statistiche in tempo reale, log su entrambi i lati, esportazione della diagnostica con un clic.

## Come funziona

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

Ogni secondo il Mac verifica se il collegamento regge (immagini saltate, tempo di andata e ritorno). Scende di un gradino quando fatica e risale quando il gradino superiore rientra nella banda misurata, con una pausa per evitare l'altalena. Un gradino che ha retto per 30 s viene ricordato per quel collegamento e riutilizzato la volta successiva.

## Installazione

1. Scarica **iMacLink-x.y.z.dmg** dall'[ultima versione](https://github.com/lucasaym/imaclink/releases/latest) e aprilo.
2. Sul Mac principale, trascina **iMacLink Host** in Applicazioni. Sull'iMac, trascina **iMacLink Viewer** in Applicazioni.
3. Collega i due Mac con un cavo Thunderbolt o Ethernet e apri le due app.

**Primo avvio.** Le app non sono ancora notarizzate da Apple, quindi macOS le blocca una volta ciascuna:
- macOS 15 Sequoia o successivo: apri l'app, chiudi il messaggio, poi vai in *Impostazioni di Sistema › Privacy e sicurezza* e fai clic su **Apri comunque**.
- macOS 14 o precedente (l'iMac, per esempio): fai clic sull'app tenendo premuto Ctrl, scegli *Apri* e poi di nuovo *Apri*.

**Autorizzazioni sul Mac.** Consenti la *Registrazione schermo* quando macOS lo chiede, poi riapri iMacLink Host. Per l'audio, macOS chiede anche di registrare l'audio di sistema. Per comandare il Mac con tastiera e mouse dell'iMac: *Accessibilità*. Il pannello indica cosa manca, con un pulsante verso l'impostazione giusta.

| | Mac principale (iMacLink Host) | iMac (iMacLink Viewer) |
|---|---|---|
| Hardware | Mac con Apple silicon | iMac Intel (sviluppato e testato su un 5K del 2015, iMac17,1) |
| macOS | 13 Ventura o successivo (14.2+ per l'audio) | 12.3 Monterey o successivo |

## Cablaggio

| Collegamento | Banda utile | Risultato |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s | BC7 a 60 fps in 5K nativo. Un iMac del 2015 ha Thunderbolt 2: adattatore Apple da Thunderbolt 3 (USB-C) a Thunderbolt 2 + cavo Thunderbolt 2 |
| **Ethernet gigabit**, diretto | 1 Gbit/s | BC7 sulla scrivania, BC1 o HEVC quando c'è molto movimento |
| Wi-Fi | variabile | disattivato per impostazione predefinita su entrambi i lati |

Con un cavo diretto, macOS assegna indirizzi 169.254.x.x e Bonjour trova l'iMac da solo. Se il rilevamento non riesce:

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Configurazione consigliata dell'iMac

1. Pannello del Mac › **iMac** (o ⌘, nel Viewer) → **Applica le impostazioni energetiche consigliate…** (password da digitare sull'iMac) e **Apri il Viewer al login**.
2. *Preferenze di Sistema › Utenti e gruppi › Opzioni login* → **login automatico** (impossibile con FileVault attivo).
3. *Preferenze di Sistema › Sicurezza e privacy › Generali* → disattiva **Richiedi la password** dopo lo stop o il salvaschermo. Altrimenti, al risveglio, la schermata di blocco dell'iMac copre l'immagine del Mac.

## Modalità coperchio chiuso (MacBook)

Collegato alla corrente, un MacBook può restare acceso con il coperchio chiuso grazie alla modalità a schermo chiuso di Apple. **A batteria, chiudere il coperchio lo mette sempre in stop**, a meno di `pmset disablesleep 1`, che richiede i privilegi di amministratore.

*Energia del Mac › Installa autorizzazione…* scrive una sola volta `/etc/sudoers.d/imaclink` (verificato con `visudo`), limitato esattamente a questi due comandi:

```
<tuo-utente> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

La modalità coperchio chiuso tiene sveglio il Mac solo durante la trasmissione. Si disattiva da sola 2 minuti dopo la disconnessione dell'iMac, sotto il 20 % di batteria, con calore critico e alla chiusura dell'app; se l'app si è bloccata, lo stop normale viene ripristinato all'avvio successivo. *Rimuovi autorizzazione…* elimina la regola. Per ripristinare tutto a mano: `sudo pmset -a disablesleep 0`.

## Diagnostica

- Log: `~/Library/Logs/iMacLink/Host.log` (Mac) e `Viewer.log` (iMac).
- Pannello dell'Host › Avanzate › **Esporta diagnostica…**: uno zip sulla Scrivania con i due log e un riepilogo.
- Sull'iMac, il tasto **i** (o ⌃⌥⌘I): statistiche a schermo (gradino, immagini al secondo, banda, tempo di elaborazione, buffer audio).

## Limiti

- È un prototipo, non testato su tutte le configurazioni. Se qualcosa non funziona come dovrebbe, apri una issue con lo zip della diagnostica.
- Lo schermo virtuale usa un'API privata di CoreGraphics (`CGVirtualDisplay`), la stessa di DeskPad e BetterDisplay. Un aggiornamento di macOS potrebbe romperla.
- L'audio richiede macOS 14.2 sul Mac. Niente microfono nell'altra direzione.
- Tastiera dell'iMac: ⌘Tab, Spotlight, Mission Control e le altre scorciatoie di sistema vengono intercettate dall'iMac prima del Viewer. I codici dei tasti sono fisici: usa lo stesso layout di tastiera sui due Mac.
- Wake-on-LAN funziona solo via Ethernet, con `womp 1` sull'iMac (compreso nelle impostazioni consigliate). Il MacBook non può essere riattivato dall'iMac.
- In duplicazione, l'immagine viene stirata se i due schermi hanno formati diversi.

## Sviluppo

Compilazione dal codice sorgente, versioni e strumenti di test: vedi il [README in inglese](README.md#development).

## Licenza

MIT, vedi [LICENSE](LICENSE). © 2026 Lucas Aymard.
