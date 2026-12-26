#!/usr/bin/env python3
"""Doc-comment coverage of the public API, as a ratchet (#136).

    scripts/doc-coverage.py            # rewrite docs/api/undocumented.txt
    scripts/doc-coverage.py --check    # fail on a new undocumented symbol (local CI)

Every public, non-SPI symbol needs a doc comment, except compiler-synthesised
conformances and members that implement a documented protocol requirement
(they show the protocol's documentation). `docs/api/undocumented.txt` lists
the symbols still missing one; it may only shrink. Run after
`scripts/api-listing.py`, which writes the symbol graphs.
"""
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PRODUCTS = ["PlanetCore", "PlanetForge", "PlanetRender"]
BASELINE = ROOT / "docs" / "api" / "undocumented.txt"
# Synthesised or framework-witness members that DocC documents from the protocol.
WITNESSES = {
    "init(from:)", "encode(to:)", "init(rawValue:)", "rawValue", "hash(into:)", "hashValue", "allCases",
    "description", "localizedDescription", "errorDescription", "id",
    "makeFromRawAttachmentValue(_:)", "rawAttachmentValueRepresentation",
    "mtkView(_:drawableSizeWillChange:)", "draw(in:)",
}
# Renderer members that implement `PlanetKitRenderer` requirements.
CONTRACT = {
    "time", "quality", "presentation", "fps", "advance(dt:)", "configure(view:)", "prepareHost(format:)",
    "prepareHost()", "encode(into:pass:size:options:)", "encode(into:pass:size:)", "capture(width:height:)",
    "capturePNG(to:width:height:)",
}


def undocumented(graphs: pathlib.Path, module: str) -> set[str]:
    data = json.loads((graphs / f"{module}.symbols.json").read_text())
    contract = {s["identifier"]["precise"] for s in data["symbols"] if s["pathComponents"] == ["PlanetKitRenderer"]}
    conformers = {r["source"] for r in data.get("relationships", [])
                  if r["kind"] == "conformsTo" and r["target"] in contract}
    parent = {r["source"]: r["target"] for r in data.get("relationships", []) if r["kind"] == "memberOf"}
    out = set()
    for s in data["symbols"]:
        if s["accessLevel"] not in ("public", "open") or s.get("spi") or s.get("docComment"):
            continue
        title = s["names"]["title"]
        if title in WITNESSES or not (title[0].isalpha() or title[0] == "_"):
            continue  # synthesised conformances and operators
        owner = parent.get(s["identifier"]["precise"])
        if title in CONTRACT and owner in conformers:
            continue
        out.add(f"{module}  " + ".".join(s["pathComponents"]))
    return out


def main() -> int:
    check = "--check" in sys.argv
    graphs = ROOT / ".build" / "out" / "symbolgraph"
    now = set().union(*(undocumented(graphs, m) for m in PRODUCTS))
    old = {l for l in BASELINE.read_text().splitlines() if l.strip()} if BASELINE.exists() else set()
    if not check:
        BASELINE.write_text("".join(f"{l}\n" for l in sorted(now)))
        print(f"doc-coverage: {len(now)} undocumented symbols listed")
        return 0
    new, fixed = sorted(now - old), sorted(old - now)
    for line in new:
        print(f"doc-coverage: undocumented: {line}")
    for line in fixed:
        print(f"doc-coverage: now documented (remove from the list): {line}")
    if new or fixed:
        print("doc-coverage: add doc comments, or run scripts/doc-coverage.py and commit docs/api/undocumented.txt.")
        return 1
    print(f"doc-coverage: unchanged, {len(now)} still to document")
    return 0


if __name__ == "__main__":
    sys.exit(main())
