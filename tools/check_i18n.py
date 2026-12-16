#!/usr/bin/env python3
"""Vérifie les traductions d'iMacLink.

- Extrait toutes les phrases anglaises du code : L("…"), Lv("…"), LKey("…"), status("…") (Host)
  et setWaiting("…") (Viewer).
- Pour chaque Resources/i18n/<code>.json : JSON valide, toutes les phrases traduites, aucune
  phrase en trop, mêmes variables %@ que l'anglais, pas de traduction vide.

    python3 tools/check_i18n.py            # rapport, code de sortie 1 si un problème
    python3 tools/check_i18n.py --keys     # liste des phrases (JSON) pour préparer une traduction
"""
import json, re, sys, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
# Appels directs ou via self. ; pas AudioTapError.status(…) ni autre méthode homonyme.
CALL = re.compile(r'(?:(?<![.\w])|(?<=self\.))(?:L|Lv|LKey|status|setWaiting)\(\s*"((?:[^"\\]|\\.)*)"')
# Les langues proposées sont lues dans Shared/L10n.swift (l'anglais, langue source, n'a pas de fichier).
LANGS = [c for c in re.findall(r'AppLanguage\(code: "([^"]+)"', (ROOT / "Shared" / "L10n.swift").read_text(encoding="utf-8")) if c != "en"]

def unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\", "'": "'"}.get(n, "\\" + n))
            i += 2
        else:
            out.append(c); i += 1
    return "".join(out)

def keys():
    found = {}
    for f in sorted((ROOT / "Host").glob("*.swift")) + sorted((ROOT / "Viewer").glob("*.swift")) + sorted((ROOT / "Shared").glob("*.swift")):
        for m in CALL.finditer(f.read_text(encoding="utf-8")):
            raw = m.group(1)
            if "\\(" in raw:
                print(f"✗ {f.name}: phrase avec interpolation Swift (interdit) : {raw[:60]}")
                continue
            k = unescape(raw)
            if k in ("…", ""):
                continue
            found.setdefault(k, f.name)
    return found

def placeholders(s):
    """Nombre de %@ et %n$@ (même règle que L10n.placeholderCount en Swift)."""
    n, i = 0, 0
    while True:
        i = s.find("%", i)
        if i < 0: return n
        rest = s[i + 1:]
        if rest.startswith("%"):
            i += 2; continue
        if rest.startswith("@"):
            n += 1
        else:
            m = re.match(r"(\d+)\$@", rest)
            if m: n += 1
        i += 1

def positional_ok(s, count):
    nums = [int(x) for x in re.findall(r"%(\d+)\$@", s)]
    if not nums: return True
    return sorted(nums) == list(range(1, count + 1)) and "%@" not in s

def main():
    ks = keys()
    if "--keys" in sys.argv:
        print(json.dumps(sorted(ks), ensure_ascii=False, indent=1)); return 0
    problems = 0
    print(f"{len(ks)} phrases dans le code")
    for k in ks:
        if placeholders(k) > 0 and re.search(r"%(?!@|%|\d+\$@)", k):
            print(f"✗ anglais : format non supporté dans « {k} »"); problems += 1
    for code in LANGS:
        path = ROOT / "Resources" / "i18n" / f"{code}.json"
        if not path.exists():
            print(f"✗ {code} : fichier manquant"); problems += 1; continue
        try:
            table = json.loads(path.read_text(encoding="utf-8"))
        except Exception as e:
            print(f"✗ {code} : JSON invalide — {e}"); problems += 1; continue
        missing = [k for k in ks if k not in table]
        extra = [k for k in table if k not in ks]
        bad = []
        for k, v in table.items():
            if not isinstance(v, str) or not v.strip():
                bad.append((k, "vide")); continue
            if k in ks:
                pk, pv = placeholders(k), placeholders(v)
                if pk != pv: bad.append((k, f"{pv} variable(s) au lieu de {pk}"))
                elif not positional_ok(v, pk): bad.append((k, "variables positionnelles incohérentes"))
                if "🧟" in k and "🧟" not in v: bad.append((k, "émoji 🧟 perdu"))
                for o, c in (("[", "]"), ("{", "}")):
                    if k.count(o) == 1 and not (v.count(o) == 1 and v.count(c) == 1 and v.index(o) < v.index(c)):
                        bad.append((k, f"marques {o}…{c} du slogan absentes ou mal placées"))
        status = "✓" if not (missing or extra or bad) else "✗"
        print(f"{status} {code:8} {len(table) - len(extra):3}/{len(ks)} traduites"
              + (f", {len(missing)} manquante(s)" if missing else "")
              + (f", {len(extra)} en trop" if extra else "")
              + (f", {len(bad)} erreur(s)" if bad else ""))
        for k in missing[:5]: print(f"    manquante : {k[:70]}")
        for k in extra[:5]: print(f"    en trop   : {k[:70]}")
        for k, why in bad[:5]: print(f"    {why} : {k[:70]}")
        problems += len(missing) + len(extra) + len(bad)
    return 1 if problems else 0

if __name__ == "__main__":
    sys.exit(main())
