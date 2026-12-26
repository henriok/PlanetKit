#!/usr/bin/env python3
"""Writes the public API of each library product as a sorted text listing.

    scripts/api-listing.py            # rewrite docs/api/*.txt
    scripts/api-listing.py --check    # fail if the listing differs (local CI)

Reads the symbol graphs from `swift package dump-symbol-graph`. Symbols
behind `@_spi` are left out: they are not part of the stable API (#130).
"""
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PRODUCTS = ["PlanetCore", "PlanetForge", "PlanetRender"]
OUT = ROOT / "docs" / "api"
# Conformance witnesses the compiler adds; they say nothing about the API.
NOISE = ("hashValue", "makeFromRawAttachmentValue", "rawAttachmentValueRepresentation")


def listing(graph_dir: pathlib.Path, module: str) -> str:
    data = json.loads((graph_dir / f"{module}.symbols.json").read_text())
    lines = set()
    for s in data["symbols"]:
        if s["accessLevel"] not in ("public", "open") or s.get("spi"):
            continue
        path = ".".join(s["pathComponents"])
        if path.split(".")[-1].split("(")[0] in NOISE:
            continue
        decl = "".join(f["spelling"] for f in s.get("declarationFragments", []))
        lines.add(f"{path}  |  {' '.join(decl.split())}")
    return "\n".join(sorted(lines)) + "\n"


def main() -> int:
    check = "--check" in sys.argv
    out = subprocess.run(["swift", "package", "dump-symbol-graph", "--minimum-access-level", "public"],
                         cwd=ROOT, capture_output=True, text=True)
    if out.returncode != 0:
        print(out.stdout[-2000:], out.stderr[-2000:])
        return 1
    graphs = ROOT / ".build" / "out" / "symbolgraph"
    if not graphs.exists():
        graphs = next(ROOT.glob(".build/**/symbolgraph"))
    OUT.mkdir(parents=True, exist_ok=True)
    changed = []
    for module in PRODUCTS:
        text = listing(graphs, module)
        target = OUT / f"{module}.txt"
        if target.exists() and target.read_text() == text:
            continue
        changed.append(module)
        if check:
            old = set(target.read_text().splitlines()) if target.exists() else set()
            new = set(text.splitlines())
            for line in sorted(old - new):
                print(f"api-listing: {module} removed: {line}")
            for line in sorted(new - old):
                print(f"api-listing: {module} added:   {line}")
        else:
            target.write_text(text)
    if check and changed:
        print("api-listing: public API changed. If intended, run scripts/api-listing.py and commit docs/api/.")
        return 1
    print("api-listing: " + ("unchanged" if not changed else "updated " + ", ".join(changed)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
