<p align="center"><img src="docs/AppIcon.png" width="160" alt="iMacLink-Symbol"></p>

# iMacLink

> 🧟 Ganz wie Frankenstein: **Dein MacBook ist das Gehirn**, **dein iMac ist der Körper**.

Einen alten iMac (5K oder einen anderen) als **kabelgebundenen externen Monitor** für einen aktuellen Mac nutzen, ganz im Sinne von Apps wie RetinaRelay oder Luna Display. Tastatur und Maus des iMac können auch den Mac steuern: MacBook zuklappen, und der iMac wird zum vollwertigen Arbeitsplatz.

Von Lucas Aymard · Version 0.5.1 · Prototyp ohne Gewähr · Oberfläche in 18 Sprachen, standardmäßig Englisch.

🇬🇧 [English](README.md) · 🇫🇷 [Français](README.fr.md) · 🇩🇪 **Deutsch** · 🇪🇸 [Español](README.es.md) · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 [简体中文](README.zh-Hans.md)

## Funktionen

- **Erweiterter oder gespiegelter Monitor**: ein virtueller Bildschirm „iMac 5K“ (2560×1440 @2x) auf dem Mac, im Vollbild auf dem iMac. Position (links, rechts, oben, unten) und Name des Monitors sind einstellbar.
- **Bildqualität, die sich anpasst**: BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps, automatisch danach gewählt, was die Verbindung schafft, oder von Hand festgelegt. Nur geänderte 64×64-Kacheln werden gesendet.
- **Geringe Latenz**: Die GPU des iMac liest BC7/BC1-Blöcke direkt, es muss nichts dekodiert werden. Der Mauszeiger ist nicht Teil des Bildes: Seine Position wird mit 250 Hz gesendet, und der iMac zeichnet seinen eigenen.
- **Ton** des Mac über die Lautsprecher des iMac, ohne Treiberinstallation (Core-Audio-Tap, macOS 14.2+), mit übertragener Lautstärke.
- **Tastatur und Maus des iMac → Mac**: Zeiger, Klicks, flüssiges Scrollen mit Trackpad oder Magic Mouse, Tastatur und Sondertasten.
- **iMac-Einstellungen vom Mac aus**: Helligkeit, Ruhezustand, Ton, Öffnen bei der Anmeldung, empfohlene Energieeinstellungen … ohne Tastatur am iMac.
- **Energie**, wie mit caffeinate oder Amphetamine: Mac wach halten, seinen Bildschirm eingeschaltet lassen, Modus mit geschlossenem Deckel für MacBooks (siehe unten).
- **Zuverlässige Wiederverbindung**: Nach dem Ruhezustand verbindet sich der Mac zuerst mit der zuletzt bekannten Adresse (etwa 1 s), dann über Bonjour; eine halb tote Verbindung wird innerhalb von 4 s erkannt; der iMac lässt sich über Ethernet aufwecken (Wake-on-LAN).
- **Kabel zuerst**: Thunderbolt Bridge oder Ethernet. WLAN wird nie für ein Kabel gehalten und ist standardmäßig aus.
- **18 Sprachen**: 🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦 (von rechts nach links) 🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼. Der iMac übernimmt die Sprache des Mac.
- **Diagnose**: Live-Statistiken, Protokolle auf beiden Seiten, Diagnose-Export mit einem Klick.

## So funktioniert es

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

Jede Sekunde prüft der Mac, ob die Verbindung mithält (ausgelassene Bilder, Umlaufzeit). Hakt es, geht er eine Stufe herunter; passt die nächsthöhere Stufe in die gemessene Bandbreite, geht er wieder hinauf, mit einer Pause dazwischen, damit es nicht hin und her springt. Eine Stufe, die 30 s gehalten hat, wird pro Verbindung gespeichert und beim nächsten Mal wiederverwendet.

## Installation

1. Lade **iMacLink-x.y.z.dmg** aus der [neuesten Version](https://github.com/lucasaym/imaclink/releases/latest) und öffne es.
2. Ziehe auf deinem Haupt-Mac **iMacLink Host** in „Programme“. Ziehe auf dem iMac **iMacLink Viewer** in „Programme“.
3. Verbinde beide Macs mit einem Thunderbolt- oder Ethernet-Kabel und öffne beide Apps.

**Erster Start.** Die Apps sind noch nicht von Apple notarisiert, deshalb blockiert macOS jede von ihnen einmal:
- macOS 15 Sequoia oder neuer: Öffne die App, schließe die Meldung, gehe dann zu *Systemeinstellungen › Datenschutz & Sicherheit* und klicke auf **Dennoch öffnen**.
- macOS 14 oder älter (zum Beispiel der iMac): Klicke bei gedrückter Ctrl-Taste auf die App, wähle *Öffnen* und dann noch einmal *Öffnen*.

**Berechtigungen auf dem Mac.** Erlaube die *Bildschirmaufnahme*, wenn macOS danach fragt, und starte iMacLink Host neu. Für den Ton fragt macOS außerdem nach der Aufnahme des Systemtons. Um den Mac mit Tastatur und Maus des iMac zu steuern: *Bedienungshilfen*. Das Panel zeigt, was fehlt, mit einer Taste zur richtigen Einstellung.

| | Haupt-Mac (iMacLink Host) | iMac (iMacLink Viewer) |
|---|---|---|
| Hardware | Mac mit Apple Silicon | iMac mit Intel (entwickelt und getestet auf einem 5K 2015, iMac17,1) |
| macOS | 13 Ventura oder neuer (14.2+ für den Ton) | 12.3 Monterey oder neuer |

## Verkabelung

| Verbindung | Nutzbare Bandbreite | Ergebnis |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s | BC7 mit 60 fps in nativem 5K. Ein iMac von 2015 hat Thunderbolt 2: Apple-Adapter Thunderbolt 3 (USB-C) auf Thunderbolt 2 + Thunderbolt-2-Kabel |
| **Gigabit-Ethernet**, direkt | 1 Gbit/s | BC7 auf dem Schreibtisch, BC1 oder HEVC bei viel Bewegung |
| WLAN | schwankend | auf beiden Seiten standardmäßig aus |

Mit einem direkten Kabel vergibt macOS Adressen 169.254.x.x, und Bonjour findet den iMac von selbst. Falls die Erkennung scheitert:

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Empfohlene Einrichtung des iMac

1. Panel des Mac › **iMac** (oder ⌘, im Viewer) → **Empfohlene Energieeinstellungen anwenden…** (Passwort am iMac eingeben) und **Viewer bei Anmeldung öffnen**.
2. *Systemeinstellungen › Benutzer & Gruppen › Anmeldeoptionen* → **automatische Anmeldung** (mit aktiviertem FileVault nicht möglich).
3. *Systemeinstellungen › Sicherheit › Allgemein* → **Passwort erforderlich** nach Ruhezustand oder Bildschirmschoner ausschalten. Sonst verdeckt der Sperrbildschirm des iMac nach dem Aufwachen das Bild des Mac.

## Modus mit geschlossenem Deckel (MacBook)

Am Stromnetz kann macOS ein MacBook mit geschlossenem Deckel wach halten (Apples Modus mit geschlossenem Display). **Im Akkubetrieb schickt das Zuklappen es immer in den Ruhezustand**, außer mit `pmset disablesleep 1`, wofür Administratorrechte nötig sind.

*Energie des Mac › Autorisierung installieren…* schreibt einmalig `/etc/sudoers.d/imaclink` (mit `visudo` geprüft), beschränkt auf genau diese zwei Befehle:

```
<dein-benutzer> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Der Modus hält den Mac dann nur während der Übertragung wach. Er schaltet sich 2 Minuten nach dem Trennen des iMac ab, unter 20 % Akku, bei kritischer Wärme und beim Beenden der App; ist die App abgestürzt, wird der normale Ruhezustand beim nächsten Start wiederhergestellt. *Autorisierung entfernen…* löscht die Regel. Alles von Hand zurücksetzen: `sudo pmset -a disablesleep 0`.

## Diagnose

- Protokolle: `~/Library/Logs/iMacLink/Host.log` (Mac) und `Viewer.log` (iMac).
- Panel des Host › Erweitert › **Diagnose exportieren…**: ein ZIP auf dem Schreibtisch mit beiden Protokollen und einer Zusammenfassung.
- Auf dem iMac die Taste **i** (oder ⌃⌥⌘I): Statistiken auf dem Bildschirm (Stufe, Bilder pro Sekunde, Bandbreite, Verarbeitungszeit, Audiopuffer).

## Grenzen

- Ein Prototyp, nicht auf allen Konfigurationen getestet. Wenn etwas nicht wie erwartet funktioniert, eröffne ein Issue mit dem Diagnose-ZIP.
- Der virtuelle Bildschirm nutzt eine private CoreGraphics-API (`CGVirtualDisplay`), dieselbe wie DeskPad und BetterDisplay. Ein macOS-Update kann sie unbrauchbar machen.
- Ton erfordert macOS 14.2 auf dem Mac. Kein Mikrofon in die andere Richtung.
- Tastatur des iMac: ⌘Tab, Spotlight, Mission Control und andere Systemkurzbefehle fängt der iMac vor dem Viewer ab. Die Tastencodes sind physisch: Verwende auf beiden Macs dieselbe Tastaturbelegung.
- Wake-on-LAN funktioniert nur über Ethernet, mit `womp 1` auf dem iMac (Teil der empfohlenen Einstellungen). Das MacBook lässt sich nicht vom iMac aus aufwecken.
- Beim Spiegeln wird das Bild gestreckt, wenn die beiden Bildschirme unterschiedliche Formate haben.

## Entwicklung

Kompilieren aus dem Quellcode, Versionen und Testwerkzeuge: siehe die [englische README](README.md#development).

## Lizenz

MIT, siehe [LICENSE](LICENSE). © 2026 Lucas Aymard.
