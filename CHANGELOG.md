# Changelog

## 0.5.1 — 2026-12-16

- **Quality no longer drops to BC1 for no reason.** Most quality drops seen in real use had a round trip of about 1,030 ms (or 2,030 ms). The cable wasn't the cause: on the iMac, macOS sometimes made the Viewer wait up to one second before handing it a surface to draw into (`nextDrawable()`), and the whole receive queue froze meanwhile. The iMac now keeps receiving, keeps the picture up to date and draws it as soon as a surface is free. Such stalls are logged in `Viewer.log`.
- **The Mac recognizes iMac-side stalls** (≥ 700 ms spent on the iMac) and no longer lowers the quality for them, even with an older Viewer. If the iMac is truly overloaded for three seconds in a row, normal adjustment takes over.
- Panel fixes found with the screenshot tool: tagline and changelog stuck in English after a language change, misaligned menus, the open section now scrolls into view, Arabic arrows, short summary when a section title is long.
- Screenshots stop at once if macOS denies screen recording, and write to their own log, `Host-snapshots.log`.

## 0.5.0 — 2026-12-16

- **18 languages, with their flags**: the usual defaults in games and films plus the world's ten most spoken languages. "System language" also maps Hong Kong and Taiwan Chinese to Traditional Chinese.
- **Stable Mac panel**: fixed size (380 × 640); it no longer changes height when a section opens or a number changes. Sections scroll inside, long texts shrink or wrap instead of overflowing, changing numbers keep a fixed width, and confirmations appear as an overlay.
- **About page**: ⓘ button next to the version number, bottom right of the panel: version, author, tagline, Mac and iMac versions, protocol, languages and version history. On the iMac: *iMacLink Viewer › About* and a button in the settings.
- **New tagline**: "🧟 Frankenstein-style: your MacBook is the brain, your iMac is the body." The Mac highlights the brain part, the iMac the body part.
- **Panel screenshots** in every language (`--snapshots`), to check the layout.

Protocol unchanged (version 3).

## 0.4.0 — 2026-12-15

- **10 languages** (the world's ten most spoken, Ethnologue 2025), English by default, Arabic laid out right to left. The iMac follows the Mac's language unless it has its own. macOS permission prompts are translated too.
- **Redrawn icon**: a 2015 iMac from the front, with a notched MacBook in the foreground.
- Discreet 🧟 tagline at the bottom of the Mac panel, on the iMac's waiting screen and in its settings.
- **Automatic quality**: a single slow second no longer collapses the bandwidth estimate; a truly degraded link lowers it by 20 % per second.
- **Test tools** in `tools/` (see [TESTS.md](TESTS.md)).

## 0.3.0 — 2026-12-15

- Purple icon for both apps and a menu bar icon (dimmed while the iMac isn't connected).
- The Host menu becomes a **panel**: live status (link, rung, latency, ping, bandwidth), collapsible sections, switches with a one-line explanation. Right-click the icon to start/stop, wake the iMac or quit.
- Redesigned iMac waiting screen.
- **iMac settings from the Mac**: brightness, wake, sleep, sound, wired only, launch at login, recommended energy settings, display off now, Viewer relaunch.
- **iMac keyboard and mouse → Mac** (Accessibility permission). ⌃⌥⌘Q, ⌃⌥⌘, and ⌃⌥⌘I stay with the Viewer.
- **Wake-on-LAN**: if the iMac stops answering for 5 s, the Mac sends the magic packet on its wired interfaces. Also available as a button.
- **Rung remembered per link**: a rung that held for 30 s is reused at the next connection.
- Fix: after sleep, the bandwidth estimate fell to 20–50 Mbit/s because the first slow 5K frame looked like a saturated link.

Protocol version 3: deploy both apps together.

## 0.2.0 — 2026-12-15

- Quality ladder BC7 / BC1 / HEVC with automatic adjustment, or a forced rung.
- Mac sound on the iMac's speakers, no driver needed (Core Audio tap, macOS 14.2+), Mac volume relayed.
- iMac position and customizable display name.
- 60 Hz ping, latency and bandwidth in the menu, logs on both sides, **Export diagnostics…**.
- Energy: prevent Mac sleep (never / while streaming / always), keep the Mac's display on, closed-lid mode with safeguards, launch at login.
- Reconnection: the connection stays open while the display sleeps, capture is rebuilt on wake, the Mac warns the iMac before sleeping and reconnects to the last known address first, half-dead connections are detected within 4 s, the virtual display is kept for 30 s after a drop.
- Viewer settings (⌘, on the iMac): keep awake, display sleep with the Mac or after N minutes, recommended energy settings, wired only, launch at login with automatic relaunch after a crash, sound and audio buffer.

## 0.1.0 — 2026-11-20

- First version: the iMac becomes a wired display for the Mac.
