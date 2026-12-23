#!/usr/bin/env bash
# Re-zip the UE4SS mod folder deterministically, write the asset + sha256 sidecar and keep
# librehaptics-mod.json in sync with it.
#   ./scripts/build_release.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-$(python -c "import json;print(json.load(open('librehaptics-mod.json'))['version'])")}"
MODID="$(python -c "import json;print(json.load(open('librehaptics-mod.json'))['id'])")"
ASSET="${MODID}-${VERSION}.zip"
mkdir -p dist
python - "mod/ue4ss/Mods/LhUE4SS" "ue4ss/Mods/LhUE4SS" "dist/$ASSET" <<'PY'
import os, sys, zipfile
src, prefix, dst = sys.argv[1], sys.argv[2], sys.argv[3]
if os.path.exists(dst): os.remove(dst)
with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    for root, _d, files in os.walk(src):
        for name in sorted(files):
            full = os.path.join(root, name)
            arc = prefix + "/" + os.path.relpath(full, src).replace("\\", "/")
            info = zipfile.ZipInfo(arc, date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            zf.writestr(info, open(full, "rb").read())
print("zipped", dst)
PY
( cd dist && sha256sum "$ASSET" > "$ASSET.sha256" )
python - "$VERSION" "$ASSET" "dist/$ASSET.sha256" <<'PY'
import json, sys, re, pathlib
version, asset, sidecar = sys.argv[1], sys.argv[2], sys.argv[3]
sha = open(sidecar, encoding="utf-8").read().split()[0]
p = pathlib.Path("librehaptics-mod.json")
cat = json.loads(p.read_text(encoding="utf-8"))
cat["version"] = version
for t in cat["targets"].values():
    for st in (t.get("install") or {}).get("steps", []):
        st["version"] = version
        if st["kind"] == "mod_zip":
            st["fileName"] = asset
        st["downloadUrl"] = re.sub(r"/download/v[^/]+/[^/]+$", f"/download/v{version}/{st['fileName']}", st.get("downloadUrl", ""))
        st["sha256"] = sha
p.write_text(json.dumps(cat, indent=2) + "\n", encoding="utf-8")
print(f"entry updated: {p} version={version} sha256={sha[:16]}...")
PY
echo "asset : dist/$ASSET ($(stat -c %s "dist/$ASSET") bytes)"
echo "sha256: $(cut -d' ' -f1 "dist/$ASSET.sha256")"
