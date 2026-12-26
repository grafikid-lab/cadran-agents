#!/bin/zsh
# Contrôle des traductions : compare les textes vus par le compilateur et Resources/en.lproj/Localizable.strings.
# Liste les clés sans traduction (code 1) et celles qui ne servent plus.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/sd"; S=$PWD
(cd "$T" && swiftc -c -Onone -swift-version 5 -target arm64-apple-macosx14.0 -module-name CadranAgents \
  -emit-localized-strings -emit-localized-strings-path sd "$S"/Sources/CadranAgents/*.swift 2>&1 | { grep "error:" || true; })
plutil -convert json -o "$T/en.json" Resources/en.lproj/Localizable.strings
python3 - "$T" <<'PY'
import glob, json, sys
used = {}
for f in glob.glob(sys.argv[1] + "/sd/*.stringsdata"):
    name = f.split("/")[-1].split(".")[0]
    if name in ("Snapshot", "Promo"): continue   # images de démonstration
    for table in json.load(open(f))["tables"].values():
        for e in table: used.setdefault(e["key"], f"{name}.swift:{e['location']['startingLine']}")
if not used: sys.exit("aucun texte extrait : le code ne compile pas ?")
known = json.load(open(sys.argv[1] + "/en.json"))
missing = {k: v for k, v in used.items() if k.strip() and k not in known}
for k, v in sorted(missing.items(), key=lambda x: x[1]): print(f"sans traduction  {v}  « {k} »")
for k in sorted(set(known) - set(used)): print(f"inutile  « {k} »")
print(f"{len(used)} textes, {len(missing)} sans traduction")
sys.exit(1 if missing else 0)
PY
