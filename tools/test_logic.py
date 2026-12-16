#!/usr/bin/env python3
"""Tests de la logique pure d'iMacLink, portée à l'identique depuis le Swift.

- Governor (réglage automatique de la qualité) : scénarios réels, dont la veille du 15/12/2026.
- Paquet magique Wake-on-LAN.
- Comptage des variables des traductions (même algorithme que L10n.placeholderCount).

    python3 tools/test_logic.py
"""
import json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
failures = 0
def check(name, cond, detail=""):
    global failures
    print(f"{'✓' if cond else '✗'} {name}" + (f" — {detail}" if detail else ""))
    if not cond: failures += 1

# ---------------------------------------------------------------- Governor (Host/Governor.swift)
LADDER = [("BC7", 60), ("BC1", 60), ("BC1", 30), ("HEVC", 60)]

class Governor:
    def __init__(self, kind, capacity_guess, remembered=None, pinned=None):
        self.rungs = list(LADDER)
        self.capacity = capacity_guess
        self.pinned = pinned
        self.lz4 = 0.7
        self.captured = self.dropped = self.sent = 0
        self.dirty = 0.0; self.worst = 0.0; self.worst_viewer = 0.0
        self.stall_streak = 0; self.capacity_before_bad = 0.0
        self.history = []
        self.bad = self.good = self.cooldown = self.upBlocked = 0
        self.backoff = 15; self.warmup = 3
        wanted = {"thunderbolt": ("BC7", 60), "ethernet": ("BC1", 60) if capacity_guess >= 800e6 else ("BC1", 30),
                  "wifi": ("HEVC", 60)}.get(kind, ("BC1", 30))
        self.index = self.rungs.index(remembered) if remembered in self.rungs else self.rungs.index(wanted)
    @property
    def current(self): return self.pinned or self.rungs[self.index]
    @property
    def settled(self): return self.rungs[self.index] if self.pinned is None and self.good >= 30 else None
    def hevc_bitrate(self): return int(min(max(self.capacity * 0.3, 20e6), 60e6))
    def note_rung_change(self): self.warmup = max(self.warmup, 2)
    def note_capture(self, frames, dropped, dirty): self.captured += frames; self.dropped += dropped; self.dirty += dirty
    def note_sent(self, b): self.sent += b
    def note_ack(self, ms, b, viewer_ms=0):
        self.worst = max(self.worst, ms)
        self.worst_viewer = max(self.worst_viewer, viewer_ms)
        if b > 256 * 1024 and ms > 1:
            bps = b * 8 / (ms / 1000)
            if bps > self.capacity: self.capacity = self.capacity * 0.7 + bps * 0.3
    def demand(self, r):
        peak = max(self.history) if self.history else 0
        f = 1.0 if r[1] >= 60 else 0.5
        return {"BC7": peak * 1.3 * 1.0 * self.lz4 * 8 * f, "BC1": peak * 1.3 * 0.5 * self.lz4 * 8 * f}.get(r[0], self.hevc_bitrate())
    def tick(self):
        try:
            self.history.append(self.dirty); self.history = self.history[-20:]
            if self.cooldown > 0: self.cooldown -= 1
            if self.upBlocked > 0: self.upBlocked -= 1
            if self.warmup > 0:
                self.warmup -= 1; return None
            stall = self.worst_viewer >= 700
            self.stall_streak = self.stall_streak + 1 if stall else 0
            if stall and self.stall_streak < 3:
                if self.bad > 0: self.capacity = max(self.capacity, self.capacity_before_bad)
                self.bad = self.good = 0
                return None
            is_bad = self.captured >= 6 and (self.dropped * 4 > self.captured or self.worst > 300)
            is_good = self.dropped * 20 <= max(self.captured, 1) and self.worst < 150
            if is_bad:
                if self.bad == 0: self.capacity_before_bad = self.capacity
                self.bad += 1; self.good = 0
                sent = self.sent * 8
                self.capacity = max(sent * 1.1, 20e6) if sent > self.capacity * 0.25 else max(self.capacity * 0.8, 20e6)
            elif is_good:
                self.good += 1; self.bad = 0
                if self.good >= 60: self.backoff = 15
            else:
                self.bad = self.good = 0
            if self.pinned is not None or self.cooldown != 0: return None
            if self.bad >= 2 and self.index < len(self.rungs) - 1:
                self.index += 1; self.upBlocked = self.backoff; self.backoff = min(self.backoff * 2, 120)
                self.cooldown = 3; self.bad = self.good = 0
                return self.rungs[self.index]
            if self.good >= 5 and self.upBlocked == 0 and self.index > 0:
                up = self.rungs[self.index - 1]
                if self.demand(up) < self.capacity * 0.6:
                    self.index -= 1; self.cooldown = 3; self.bad = self.good = 0
                    return self.rungs[self.index]
            return None
        finally:
            self.captured = self.dropped = self.sent = 0; self.dirty = 0.0; self.worst = 0.0; self.worst_viewer = 0.0

PX5K = 5120 * 2880
def second(g, frames=60, dropped=0, dirty=0.02 * PX5K, sent=1_000_000, ack=20, viewer=0):
    g.note_capture(frames, dropped, dirty); g.note_sent(sent)
    if ack is not None: g.note_ack(ack, sent // max(frames, 1), viewer)
    r = g.tick()
    if r: g.note_rung_change()
    return r

# A. La veille du 15/12 : reconnexion, 1re seconde lente (image 5K complète), presque rien d'envoyé.
g = Governor("ethernet", 900e6)
second(g, frames=60, dropped=20, sent=2_000_000, ack=450)
for _ in range(8): second(g)
check("A. veille : l'estimation reste au niveau du gigabit", g.capacity >= 800e6, f"{g.capacity/1e6:.0f} Mbit/s (avant : 20 Mbit/s)")
check("A. veille : remonte en BC7 sur le bureau", g.current == ("BC7", 60), str(g.current))

# B. Saturation réelle en BC7 (vidéo plein écran) : on descend, l'estimation suit le débit mesuré.
g = Governor("ethernet", 900e6, remembered=("BC7", 60))
for _ in range(3): second(g)
steps = [second(g, frames=60, dropped=30, dirty=0.9 * PX5K, sent=110_000_000, ack=400) for _ in range(4)]
check("B. saturation : descente d'un palier", ("BC1", 60) in steps, str(steps))
check("B. saturation : estimation = débit mesuré", 900e6 <= g.capacity <= 1_000e6, f"{g.capacity/1e6:.0f} Mbit/s")

# C. Lien vraiment dégradé où presque rien ne passe : l'estimation baisse et on ne remonte pas trop tôt.
g = Governor("ethernet", 900e6)
for _ in range(3): second(g)
for _ in range(20): second(g, frames=60, dropped=40, dirty=0.3 * PX5K, sent=1_000_000, ack=900)
check("C. lien dégradé : l'estimation converge vers le bas en 20 s", g.capacity < 60e6, f"{g.capacity/1e6:.0f} Mbit/s")
check("C. lien dégradé : débit HEVC ramené au minimum", g.hevc_bitrate() <= 20e6, f"{g.hevc_bitrate()/1e6:.0f} Mbit/s")
check("C. lien dégradé : on a quitté BC7/BC1-60", g.index >= 2, str(g.current))

# D. Palier mémorisé pour ce lien : ouverture directe dessus.
g = Governor("ethernet", 900e6, remembered=("BC7", 60))
check("D. palier mémorisé repris à l'ouverture", g.current == ("BC7", 60))
g = Governor("ethernet", 900e6, remembered=("XYZ", 1))
check("D. palier mémorisé inconnu ignoré", g.current == ("BC1", 60))

# E. Mémorisation : stable 30 s → settled ; palier forcé → jamais mémorisé.
g = Governor("ethernet", 900e6)
for _ in range(40): second(g)
check("E. palier stable 30 s proposé à la mémorisation", g.settled is not None, str(g.settled))
g = Governor("ethernet", 900e6, pinned=("BC1", 30))
for _ in range(40): second(g)
check("E. palier forcé jamais mémorisé", g.settled is None)

# F. Warm-up : 3 secondes ignorées à l'ouverture, 2 après un changement de palier.
g = Governor("ethernet", 900e6)
for _ in range(3): second(g, frames=60, dropped=60, sent=100, ack=900)
check("F. ouverture : 3 s ignorées", g.bad == 0 and g.capacity == 900e6)

# G. Le 16/12 à 07:51 : l'affichage de l'iMac cale 1 s (Viewer 0.5.0). 1re seconde : images
#    accumulées sans réponse ; 2e : l'accusé revient à 1034 ms, dont 1030 ms passés sur l'iMac.
g = Governor("ethernet", 900e6, remembered=("BC7", 60))
for _ in range(10): second(g)
steps = [second(g, frames=13, dropped=13, sent=20_000, ack=None),
         second(g, frames=13, dropped=13, sent=20_000, ack=1034, viewer=1030)]
for _ in range(5): steps.append(second(g))
check("G. calage de l'iMac : pas de descente", g.current == ("BC7", 60) and not any(steps), str(steps))
check("G. calage de l'iMac : estimation du débit intacte", g.capacity >= 900e6, f"{g.capacity/1e6:.0f} Mbit/s")
# Même calage deux secondes de suite (« aller-retour 2034 ms » du 15/12) : toujours rien.
g = Governor("ethernet", 900e6, remembered=("BC7", 60))
for _ in range(10): second(g)
steps = [second(g, frames=13, dropped=13, sent=20_000, ack=None),
         second(g, frames=13, dropped=13, sent=20_000, ack=1034, viewer=1030),
         second(g, frames=13, dropped=13, sent=20_000, ack=1034, viewer=1030)]
check("G. calage de 2 s : pas de descente", not any(steps), str(steps))
# iMac vraiment débordé (lent à chaque seconde) : le réglage normal finit par descendre.
g = Governor("ethernet", 900e6, remembered=("BC7", 60))
for _ in range(10): second(g)
steps = [second(g, frames=40, dropped=25, sent=5_000_000, ack=900, viewer=850) for _ in range(8)]
check("G. iMac débordé en continu : descente quand même", any(steps), str(steps))

# ---------------------------------------------------------------- Wake-on-LAN (Host/Input.swift)
def magic(mac):
    parts = [p for p in re.split(r"[:-]", mac)]
    try: b = [int(p, 16) for p in parts]
    except ValueError: return None
    if len(b) != 6 or b == [0] * 6 or any(x > 255 for x in b): return None
    return bytes([0xFF] * 6 + b * 16)
p = magic("0c:4d:e9:a1:b2:c3")
check("WoL : paquet de 102 octets", p is not None and len(p) == 102)
check("WoL : 6×FF puis 16 fois l'adresse", p[:6] == b"\xff" * 6 and p[6:12] == bytes([0x0c, 0x4d, 0xe9, 0xa1, 0xb2, 0xc3]) and p[-6:] == p[6:12])
check("WoL : adresse nulle refusée", magic("00:00:00:00:00:00") is None)
check("WoL : adresse invalide refusée", magic("zz:00:00:00:00:00") is None and magic("0c:4d") is None)

# ---------------------------------------------------------------- Variables des traductions (Shared/L10n.swift)
def placeholder_count(s):
    count, i = 0, 0
    while True:
        i = s.find("%", i)
        if i < 0: return count
        rest = s[i + 1:]
        if rest.startswith("%"): i += 2; continue
        if rest.startswith("@"): count += 1
        else:
            j = 0
            while j < len(rest) and rest[j].isdigit(): j += 1
            if j > 0 and rest[j:j + 2] == "$@": count += 1
        i += 1
check("L10n : « %@ · %@ fps » → 2", placeholder_count("%@ · %@ fps") == 2)
check("L10n : « %1$@ %2$@ » → 2", placeholder_count("%2$@ / %1$@") == 2)
check("L10n : « 100 %% » → 0", placeholder_count("100 %%") == 0)
check("L10n : « %.0f » non compté", placeholder_count("%.0f") == 0)
bad = []
for f in sorted((ROOT / "Resources" / "i18n").glob("*.json")):
    for k, v in json.loads(f.read_text(encoding="utf-8")).items():
        if placeholder_count(k) != placeholder_count(v): bad.append((f.stem, k))
check("L10n : chaque traduction a autant de variables que l'anglais (algorithme Swift)", not bad, str(bad[:3]))

print(f"\n{'✓ tout passe' if not failures else f'✗ {failures} échec(s)'}")
sys.exit(1 if failures else 0)
