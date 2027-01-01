#!/usr/bin/env python3
"""Dopo una build: ogni testo estratto da Xcode deve avere italiano e inglese nel catalogo, con gli stessi segnaposto.
L'italiano va scritto anche se è uguale alla chiave: dove manca, iOS ripiega sull'inglese."""
import glob, json, os, re, sys

def values(x):  # i testi di una localizzazione, anche dentro plurali e gruppi di frasi
    if isinstance(x, dict): return ([x["value"]] if "value" in x else []) + x.get("values", []) + [v for k, y in x.items() if k != "values" for v in values(y)]
    return []

marks = lambda s: sorted(re.findall(r"%(?:\d+\$)?(?:@|lld|d)|\$\{\w+\}", s))
bad, seen = [], 0
for f in glob.glob("build/Build/Intermediates.noindex/Tipmark.build/**/*.stringsdata", recursive=True):
    data, target = json.load(open(f)), "Widget" if "/TipmarkWidget.build/" in f else "Tipmark"
    if "/TipmarkTests.build/" in f or not os.path.exists(data["source"]): continue
    for table, entries in data["tables"].items():
        path = f"{target}/{table}.xcstrings"
        strings = json.load(open(path))["strings"] if os.path.exists(path) else {}
        for key in {e["key"] for e in entries} - {""}:
            seen += 1
            for lang in ("it", "en"):
                found = values(strings.get(key, {}).get("localizations", {}).get(lang, {}))
                if not found or any(marks(v) != marks(key) for v in (found[:1] if table == "AppShortcuts" else found)): bad.append(f"{path} ({lang}): {key!r}")
if not seen: bad.append("nessun testo estratto: serve prima una build")
print("\n".join(["Manca la traduzione, o i segnaposto sono diversi:", *sorted(set(bad))]) if bad else f"Traduzioni complete ({seen} testi)")
sys.exit(bool(bad))
