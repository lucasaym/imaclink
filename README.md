<p align="center"><img src="docs/AppIcon.png" width="160" alt="iMacLink icon"></p>

# iMacLink

> 🧟 Frankenstein-style: **your MacBook is the brain**, **your iMac is the body**.

Use an old iMac (5K or other) as a **wired external display** for a recent Mac, in the spirit of apps like RetinaRelay or Luna Display. The iMac's keyboard and mouse can drive the Mac too: close the MacBook's lid and the iMac becomes a full workstation.

By Lucas Aymard · version 0.5.1 · prototype, no warranty · interface in 18 languages, English by default.

🇬🇧 **English** · 🇫🇷 [Français](README.fr.md) · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 [Español](README.es.md) · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 [简体中文](README.zh-Hans.md)

## Features

- **Extended or mirrored display**: a virtual "iMac 5K" screen (2560×1440 @2x) on the Mac, shown full screen on the iMac. Position (left, right, above, below) and display name are customizable.
- **Picture quality that adapts**: BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps, picked automatically from what the link can carry, or forced by hand. Only the changed 64×64 tiles are sent.
- **Low latency**: the iMac's GPU reads BC7/BC1 blocks as they are, with nothing to decode. The cursor isn't part of the picture: its position goes out at 250 Hz and the iMac draws its own.
- **Sound** from the Mac on the iMac's speakers, with no driver to install (Core Audio tap, macOS 14.2+), and the Mac's volume relayed.
- **iMac keyboard and mouse → Mac**: pointer, clicks, smooth trackpad / Magic Mouse scrolling, keyboard and modifiers.
- **iMac settings from the Mac**: brightness, sleep, sound, launch at login, recommended energy settings… no keyboard needed on the iMac.
- **Energy**, like caffeinate or Amphetamine: keep the Mac awake, keep its display on, closed-lid mode for MacBooks (see below).
- **Reliable reconnection**: after sleep, the Mac reconnects to the last known address first (about 1 s), then through Bonjour; a half-dead connection is caught within 4 s; the iMac can be woken over Ethernet (Wake-on-LAN).
- **Wired first**: Thunderbolt Bridge or Ethernet. Wi-Fi is never mistaken for a cable and is off by default.
- **18 languages**: 🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦 (right-to-left) 🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼. The iMac follows the Mac's language.
- **Diagnostics**: live stats, logs on both sides, one-click diagnostics export.

## How it works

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

Every second, the Mac checks whether the link keeps up (dropped frames, round trip). It steps down a rung when it struggles and steps back up when the rung above fits the measured bandwidth, with a cooldown to avoid bouncing. A rung that held for 30 s is remembered per link and reused at the next connection.

## Install

1. Download **iMacLink-x.y.z.dmg** from the [latest release](https://github.com/lucasaym/imaclink/releases/latest) and open it.
2. On your main Mac, drag **iMacLink Host** to Applications. On the iMac, drag **iMacLink Viewer** to Applications.
3. Connect both Macs with a Thunderbolt or Ethernet cable and open both apps.

**First launch.** The apps aren't notarized by Apple yet, so macOS blocks each of them once:
- macOS 15 Sequoia or later: open the app, click *Done*, then go to *System Settings › Privacy & Security* and click **Open Anyway**.
- macOS 14 or earlier (the iMac, for example): Control-click the app, choose *Open*, then *Open* again.

**Permissions on the Mac.** Allow *Screen Recording* when asked, then relaunch iMacLink Host. For sound, macOS also asks to record system audio. To drive the Mac with the iMac's keyboard and mouse: *Accessibility*. The panel shows what's missing, with a button to the right setting.

| | Main Mac (iMacLink Host) | iMac (iMacLink Viewer) |
|---|---|---|
| Hardware | Apple silicon Mac | Intel iMac (built and tested on a 5K 2015, iMac17,1) |
| macOS | 13 Ventura or later (14.2+ for sound) | 12.3 Monterey or later |

## Cabling

| Link | Usable bandwidth | Result |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s | BC7 60 fps at native 5K. A 2015 iMac has Thunderbolt 2: Apple Thunderbolt 3 (USB-C) to Thunderbolt 2 adapter + Thunderbolt 2 cable |
| **Gigabit Ethernet**, direct | 1 Gbit/s | BC7 on the desktop, BC1 or HEVC when a lot moves |
| Wi-Fi | varies | off by default on both sides |

With a direct cable, macOS assigns 169.254.x.x addresses and Bonjour finds the iMac by itself. If discovery fails:

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Recommended iMac setup

1. Mac panel › **iMac** (or ⌘, in the Viewer) → **Apply recommended energy settings…** (password typed on the iMac) and **Open the Viewer at login**.
2. *System Preferences › Users & Groups › Login Options* → **automatic login** (not possible with FileVault on).
3. *System Preferences › Security & Privacy › General* → uncheck **Require password** after sleep or screen saver. Otherwise, after waking, the iMac's lock screen hides the Mac's picture.

Viewer settings can be changed from the Mac's panel, or over SSH:

```bash
ssh you@your-imac.local defaults write com.lucasaymard.imaclink.viewer keepAwake -int 2
```

| Key | Values (default in bold) |
|---|---|
| `keepAwake` | 0 never, 1 while connected, **2 always** |
| `sleepDisplayWithHost` | **true** / false |
| `blankAfterMinutes` | 1, **5**, 15, 0 = never |
| `wiredOnly` | **true** / false |
| `timeoutSeconds` | 2, **4**, 8 |
| `audioEnabled` / `audioBufferMs` | **true** / **60** |

## Closed-lid mode (MacBook)

When a MacBook is plugged in, macOS can keep it awake with the lid closed (Apple's closed-display mode). **On battery, closing the lid always puts it to sleep**, unless `pmset disablesleep 1` is set, which needs administrator rights.

*Mac energy › Install authorization…* writes `/etc/sudoers.d/imaclink` once (checked with `visudo`), limited to these two exact commands:

```
<your-user> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Closed-lid mode then keeps the Mac awake only while streaming. It turns itself off 2 minutes after the iMac disconnects, below 20 % battery, on critical heat and when the app quits; if the app crashed, normal sleep is restored at the next launch. *Remove authorization…* deletes the rule. To reset everything by hand: `sudo pmset -a disablesleep 0`.

## Diagnostics

- Logs: `~/Library/Logs/iMacLink/Host.log` (Mac) and `Viewer.log` (iMac).
- Host panel › Advanced › **Export diagnostics…**: a zip on the Desktop with both logs and a summary (iMac settings and permissions included).
- On the iMac, press **i** (or ⌃⌥⌘I): on-screen stats (rung, frames per second, bandwidth, processing time, audio buffer).

## Development

**Building from source** needs only the Command Line Tools (`xcode-select --install`), no Xcode project. From the main Mac, this builds both apps, installs the Host here and the Viewer on the iMac over SSH:

```bash
bash build.sh all --install --deploy you@your-imac.local
```

| Command | Does |
|---|---|
| `bash build.sh host --install` | Host only, installed and launched on this Mac |
| `bash build.sh viewer --deploy you@your-imac.local` | Viewer only, sent to and installed on the iMac |
| `bash build.sh viewer --install` | Viewer built and installed on the current machine (any iMac with macOS 10.15+) |
| `bash build.sh` | detects the machine: iMac → Viewer, otherwise → Host |

Self-built apps are signed ad hoc, so macOS asks for the permissions again after each rebuild.

**Releases** are built by GitHub: publishing a release with a `vX.Y.Z` tag that matches `VERSION` in `build.sh` runs [`.github/workflows/release.yml`](.github/workflows/release.yml), which builds both apps on a GitHub Mac, packs them with `tools/make_dmg.sh` and attaches the `.dmg` to the release.

Before each release:

```bash
python3 tools/check_i18n.py      # every language has every phrase, same placeholders
python3 tools/check_protocol.py  # every message sent on one side is handled on the other
python3 tools/test_logic.py      # automatic quality scenarios, Wake-on-LAN packet
```

- **Panel screenshots in every language** (macOS 14+): `open -n -a "/Applications/iMacLink Host.app" --args --snapshots ~/Desktop/snapshots` writes 126 images (7 pages × 18 languages) with a demo iMac, then quits. It needs the Screen Recording permission.
- **Adding a language**: copy `Resources/i18n/fr.json` to `<code>.json` and translate the values (keys are the English phrases), add the language and its flag to `L10n.languages` in `Shared/L10n.swift`, create `Resources/InfoPlist/<code>.lproj/InfoPlist.strings`, then run `python3 tools/check_i18n.py`.
- **Icons**: `Resources/AppIcon.icns` and the menu bar icons are generated by `docs/make_icon.py` and `docs/make_status_icon.py` (Python + cairocffi).
- Code comments and logs are still in French; translation is in progress.

Test report: [TESTS.md](TESTS.md) · version history: [CHANGELOG.md](CHANGELOG.md).

## Limitations

- A prototype, not tested on every setup. If it doesn't build or behaves oddly, open an issue with the Terminal output or the diagnostics zip.
- The virtual display uses a private CoreGraphics API (`CGVirtualDisplay`), the same one DeskPad and BetterDisplay use. A macOS update may break it.
- Sound needs macOS 14.2 on the Mac. No microphone in the other direction.
- iMac keyboard: ⌘Tab, Spotlight, Mission Control and other system shortcuts are caught by the iMac before the Viewer. Key codes are physical: use the same keyboard layout on both Macs.
- Wake-on-LAN works over Ethernet only, with `womp 1` on the iMac (part of the recommended settings). The MacBook can't be woken from the iMac.
- In mirroring, the picture is stretched if the two screens have different shapes.

## License

MIT, see [LICENSE](LICENSE). © 2026 Lucas Aymard.
