#!/bin/bash
# Puts the current Playroom page and your shelves inside the app, so it works offline. Uses ../playroom, or downloads it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="${PLAYROOM:-$HERE/../playroom}"
[ -d "$ROOT" ] || { ROOT="$HERE/build/playroom"; [ -d "$ROOT" ] || git clone -q --depth 1 https://github.com/zacfink/playroom.git "$ROOT"; }
python3 - "$ROOT" "$HERE/Playroom/Web" <<'PY'
import json, sys, pathlib
root, web = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
web.mkdir(parents=True, exist_ok=True)
shelves = {f.name.split(".")[0]: json.loads(f.read_text()) for f in sorted((root / "shelves").glob("*.playroom.json"))}
(web / "shelves.json").write_text(json.dumps(shelves))
comp_dir = root / "components"
bundled = {}
if comp_dir.exists():
    for p in sorted(comp_dir.rglob("*.html")):
        if p.is_file() and not any(part.startswith(".") for part in p.relative_to(comp_dir).parts):
            bundled["/".join(p.relative_to(comp_dir).parts)] = p.read_text(encoding="utf-8", errors="replace")
(web / "bundled-components.json").write_text(json.dumps(bundled))
PY
