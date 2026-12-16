#!/usr/bin/env python3
"""Vérifie que le Host (Mac) et le Viewer (iMac) parlent le même protocole.

- MsgType, ViewerCaps, InputKind : valeurs uniques.
- Chaque message envoyé par un côté est traité par l'autre (et inversement).
- Chaque ordre ViewerCommand envoyé par le Host est traité par le Viewer (et inversement).
- Chaque champ de ViewerState est rempli par le Viewer.
- Chaque InputKind envoyé par le Viewer est traité par le Host.

    python3 tools/check_protocol.py
"""
import re, sys, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
read = lambda *parts: "\n".join((ROOT / p).read_text(encoding="utf-8") for p in parts)
proto = read("Shared/Protocol.swift")
host = read(*[f"Host/{f.name}" for f in sorted((ROOT / "Host").glob("*.swift"))])
viewer = read(*[f"Viewer/{f.name}" for f in sorted((ROOT / "Viewer").glob("*.swift"))])
problems = []

def enum_cases(name):
    body = re.search(r"enum %s: UInt32 \{(.*?)\n\}" % name, proto, re.S).group(1)
    return {m.group(1): int(m.group(2)) for m in re.finditer(r"case (\w+) = (\d+)", body)}

def check_unique(label, d):
    vals = list(d.values())
    dup = {v for v in vals if vals.count(v) > 1}
    print(f"{'✓' if not dup else '✗'} {label} : {len(d)} valeurs uniques" if not dup else f"✗ {label} : doublons {dup}")
    if dup: problems.append(label)

msg = enum_cases("MsgType")
check_unique("MsgType", msg)
check_unique("InputKind", enum_cases("InputKind"))
caps = {m.group(1): int(m.group(2)) for m in re.finditer(r"static let (\w+) = ViewerCaps\(rawValue: 1 << (\d+)\)", proto)}
check_unique("ViewerCaps", caps)

def sent(src):
    return set(re.findall(r"(?:sendMessage|send)\(\.(\w+)", src))

def handled(src):
    return set(re.findall(r"case \.(\w+)(?: where|:)", src)) & set(msg)

hs, vs = sent(host) & set(msg), sent(viewer) & set(msg)
hh, vh = handled(host), handled(viewer)
# Le canal est lu par accept() côté Viewer (type == .channel).
if re.search(r"type == \.channel", viewer): vh.add("channel")
for t in sorted(hs):
    ok = t in vh
    print(f"{'✓' if ok else '✗'} Mac → iMac  .{t:16} {'traité' if ok else 'NON TRAITÉ par le Viewer'}")
    if not ok: problems.append(t)
for t in sorted(vs):
    ok = t in hh
    print(f"{'✓' if ok else '✗'} iMac → Mac  .{t:16} {'traité' if ok else 'NON TRAITÉ par le Host'}")
    if not ok: problems.append(t)
for t in sorted(set(msg) - hs - vs):
    print(f"✗ .{t} n'est jamais envoyé"); problems.append(t)
for t in sorted((vh - hs)):
    print(f"✗ le Viewer traite .{t} que le Host n'envoie jamais"); problems.append(t)
for t in sorted((hh - vs)):
    print(f"✗ le Host traite .{t} que le Viewer n'envoie jamais"); problems.append(t)

host_cmds = set(re.findall(r'ViewerCommand\("(\w+)"', host))
apply_body = re.search(r"private func apply\(_ cmd: ViewerCommand\) \{(.*?)\n    \}\n", viewer, re.S).group(1)
viewer_cmds = set(re.findall(r'case "(\w+)"', apply_body))
for c in sorted(host_cmds | viewer_cmds):
    ok = c in host_cmds and c in viewer_cmds
    side = "" if ok else (" (envoyé, jamais traité)" if c in host_cmds else " (traité, jamais envoyé)")
    print(f"{'✓' if ok else '✗'} ordre « {c} »{side}")
    if not ok: problems.append(c)

fields = re.findall(r"^\s+var (\w+)(?::[^=\n]+)? = ", re.search(r"struct ViewerState: Codable, Equatable \{(.*?)\n\}", proto, re.S).group(1), re.M)
state_body = re.search(r"private func currentState\(\) -> ViewerState \{(.*?)\n    \}\n", viewer, re.S).group(1)
for f in fields:
    ok = re.search(r"st\.%s = " % f, state_body) is not None
    if not ok:
        print(f"✗ ViewerState.{f} jamais rempli par le Viewer"); problems.append(f)
print(f"✓ ViewerState : {len(fields)} champs, tous remplis par le Viewer" if all(re.search(r"st\.%s = " % f, state_body) for f in fields) else "")

kinds = enum_cases("InputKind")
v_kinds = set(re.findall(r"kind = \.(\w+)", viewer)) | set(re.findall(r"sendInput\(InputKind\.(\w+)", viewer))
inj = re.search(r"func handle\(_ body: Data, display: CGDirectDisplayID\) \{(.*?)\n    \}\n", host, re.S).group(1)
h_kinds = set(re.findall(r"case \.(\w+)(?: where|:)", inj))
for k in sorted(kinds):
    ok = (k in v_kinds) and (k in h_kinds)
    print(f"{'✓' if ok else '✗'} évènement .{k:12} envoyé par l'iMac : {'oui' if k in v_kinds else 'non'}, rejoué par le Mac : {'oui' if k in h_kinds else 'non'}")
    if not ok: problems.append(k)

# Tailles des évènements : octets écrits par le Viewer = taille minimale exigée par le Host.
handler = re.search(r"private func handleLocalEvent\(_ e: NSEvent\) -> NSEvent\? \{(.*?)\n    \}\n", viewer, re.S).group(1)
for m in re.finditer(r"kind = \.(\w+)(.*?)(?=\n        case |\n        default:)", handler, re.S):
    k, block = m.group(1), m.group(2)
    written = 4 + 4 * len(re.findall(r"w\.(?:f32|u32)\(", block))
    g = re.search(r"case \.%s where body\.count >= (\d+)" % k, inj)
    need = int(g.group(1)) if g else None
    ok = need == written
    print(f"{'✓' if ok else '✗'} taille .{k:12} iMac écrit {written} octets, Mac exige {need}")
    if not ok: problems.append("taille " + k)

print("\n" + ("✓ protocole cohérent" if not problems else f"✗ {len(problems)} problème(s)"))
sys.exit(1 if problems else 0)
