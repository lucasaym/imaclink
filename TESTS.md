# iMacLink 0.5.1 test report

Run on 2026-12-16. The tools live in `tools/` and are re-run after every change.

| # | What is tested | How | Result |
|---|---|---|---|
| 1 | Swift syntax of all 24 files | tree-sitter-swift parser | ✓ |
| 2 | Translations: 202 phrases × 17 languages, same `%@` placeholders, 🧟 emoji and tagline markers `[ ]` `{ }` kept | `python3 tools/check_i18n.py` | ✓ 202/202 everywhere |
| 3 | No interface text left hard-coded | automatic extraction of `L()`, `Lv()`, `status()`, `setWaiting()`, `LKey()` | ✓ |
| 4 | Translation arguments are all strings (no number passed to `%@`) | review of every call with arguments | ✓ |
| 5 | Protocol: 21 messages, each sent on one side and handled on the other | `python3 tools/check_protocol.py` | ✓ |
| 6 | Mac → iMac commands: 17 sent = 17 handled (including `language`) | same | ✓ |
| 7 | iMac state: 16 fields, all filled in | same | ✓ |
| 8 | Keyboard/mouse: 6 events, sizes written by the iMac = sizes expected by the Mac | same | ✓ |
| 9 | `build.sh`: bash 3.2, good practices | `bash -n`, `shellcheck` | ✓ no warnings |
| 10 | `build.sh host` then `viewer`, end to end | run with stubbed `swiftc`, `codesign`, `ditto`, `ssh`… | ✓ complete apps, valid Info.plist (region `en`), 17 translation files + 18 `.lproj` in each app, every permission prompt translated into all 18 languages |
| 11 | Automatic quality: real sleep/wake replayed | `python3 tools/test_logic.py` (one-to-one port) | ✓ the estimate stays at 900 Mbit/s (instead of 20) |
| 12 | Automatic quality: real saturation, degraded link, remembered rung, forced rung, startup | same | ✓ |
| 12b | iMac display stall (1 s, 2 s): no step down and no drop of the estimate; iMac overloaded all the time: still steps down | `python3 tools/test_logic.py`, scenario G (replays a real 1,034 ms stall) | ✓ |
| 13 | Wake-on-LAN packet (102 bytes, invalid addresses rejected) | same | ✓ |
| 14 | Icons: `.icns` readable from 16 to 1024 px, template menu bar icon | Pillow | ✓ |
| 15 | Panel footer in the longest language: globe (170 px) + ⓘ version + Quit fit in 352 px | computed on the longest translations ("Idioma del sistema", "বন্ধ করুন") | ✓ |
| 16 | Author credited as "Lucas Aymard" everywhere in the apps and docs | search across the project | ✓ |
| 17 | Build: Host (arm64, macOS 13) and Viewer (x86_64, macOS 12.3) | on an Apple silicon MacBook Pro, Command Line Tools | ✓ 0 errors, 0 warnings |
| 18 | Layout in 18 languages, 7 pages (home, display, input, energy, iMac, advanced, about) | `--snapshots`: 126 screenshots, contact sheets per page | first pass (dark mode): 6 defects, fixed; second pass on the installed 0.5.1 (light mode): ✓ nothing overflows, tagline translated everywhere, menus aligned, open section visible, Arabic arrows correct |
| 18b | Cause of the drops to BC1 seen in real use | 24 drops reviewed in the logs: most had a ~1,020–1,080 ms or ~2,030 ms round trip, the signature of the iMac waiting 1 s in `nextDrawable()` | ✓ cause found, fixed in 0.5.1 |
| 19 | Real use: panel, languages, Arabic right to left, iMac keyboard/mouse, Wake-on-LAN, sleep | on both Macs | in progress |

## Layout changes in 0.5.0 (against the panel "jumping")

- Fixed-size panel (380 × 640): fixed `NSPopover.contentSize`, empty `sizingOptions`, no height computed when a section opens.
- Status card with a constant minimum height, sections inside a `ScrollView`.
- Fixed-width digits (`monospacedDigit`): bandwidth and latency no longer shift their row.
- One-line labels that shrink if needed; truncated section summaries; fixed-width pop-up menus (140 px); segmented choices below their title.
- Button pairs side by side, or stacked when the language is too long (`ViewThatFits`).
- Confirmation message as an overlay at the bottom, without pushing the content.

## Defects found with the screenshots (first pass) and fixed

1. **Footer tagline stuck in English** in the 17 other languages. The `TaglineText` view had no property that changes with the language, so SwiftUI considered it unchanged and kept the old text. Same defect for the changelog (`ChangelogBlock`). Fix: a `lang` property in both views. This also affected real use (changing the language in the panel).
2. **Fifth row of the status card shrunk** ("Débit", "Durchsatz"…): the 124 px card was a few pixels too short. Minimum height of 128 px instead of a fixed height.
3. **Misaligned pop-up menus** in the iMac section: a menu takes the width of its text and was centered in its column. Now right-aligned.
4. **Arabic**: a closed section's arrow pointed right and an open one's pointed up. Explicit symbols (left / down) instead of a rotation.
5. **Open section at the bottom of the list** (Energy, iMac): its content stayed hidden under the footer. The list now scrolls to the open section by itself.
6. **"Control the M…" summary cut off** when the section title is long: a short summary ("On" / "Aan" / "Activé"…) replaces it when it doesn't fit.

## Other defects found and fixed during testing

- 0.4: permission prompts left in French in the Info.plist, sound error messages in French, mixed-language diagnostics summary, bandwidth estimate collapsing after sleep.
- 0.5: an extra key in `ja.json` (removed); the iMac tagline styling moved out of the waiting view so the settings and About page can use it too; the screenshot tool restricted to the main thread (`@MainActor`) for recent Swift compilers.

## To check on real hardware (points 17 to 19)

0. **0.5.1**: use the Mac for an hour as usual; `Host.log` should show no more step down with a ~1,030 ms round trip. If `Viewer.log` contains a display stall line, note what was happening on the iMac at that moment.
1. Panel: every section opens without the panel changing size; nothing overflows its card.
2. Language: switch to German (long texts), Arabic (mirrored layout), Japanese, then back to English; the iMac follows.
3. ⓘ version at the bottom right: the About page opens, "Back" returns to the panel, the changelog shows in the chosen language (French or English).
4. Tagline: *your MacBook is the brain* in purple on the Mac, *your iMac is the body* in purple on the iMac.
5. iMac keyboard/mouse, Wake-on-LAN, Mac sleep: as in 0.4.
