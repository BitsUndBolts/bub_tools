#!/usr/bin/env python3
"""MKLIST.PY - writes BUBTOOLS.JSN, the Pigeon live list of this repository's tools.

The Pigeon (Pigeon 1149) reads BUBTOOLS.JSN from GitHub when a DOS PC opens it, so every
DOS and Windows 9x tool in this repository can be fetched on the old PC with COO:

    COO SOURCES+ BUBT https://raw.githubusercontent.com/BitsUndBolts/bub_tools/main/BUBTOOLS.JSN
    COO DIR BUBT:

The pigeon1149.com list BUB links it as its folder BUB:\\BUBTOOLS.

What goes into the list (nothing to maintain by hand):
- every tool folder whose bin/ holds a program (.COM, .EXE or .BAT), in the order of the
  table in README.md, in the folder DOS or WIN9X (by the "Platform:" line of the tool's README);
- a tool with one file in bin/ becomes one link, a tool with several files a folder of them;
- the note is the head of the tool's description in the README table (before the colon), cut to
  fit COO's DIR line;
- the links point to the files on main, so a new build is live as soon as it is pushed.

Usage (repository root):
    python MKLIST.PY            write BUBTOOLS.JSN
    python MKLIST.PY --check    exit 1 if BUBTOOLS.JSN is out of date (nothing written)

Run it after adding, removing or renaming a tool or a file in a bin/ folder, or after changing
a description in the README table. Rebuilding a binary needs no new list.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "BUBTOOLS.JSN"
RAW = "https://raw.githubusercontent.com/BitsUndBolts/bub_tools/main/"
PROGRAMS = {".COM", ".EXE", ".BAT"}
# COO DIR shows "name - note" in the rest of its 79-column line: 33 characters, 26 on a .ZIP
# line (its [ZIP] mark) - longer notes are cut there with "...".
def room_for(file: str) -> int:
    return 26 if file.upper().endswith(".ZIP") else 33


def table_rows() -> list[tuple[str, str, str]]:
    """(folder, tool name, description) from the Tools table in README.md, in its order."""
    rows = []
    for line in (ROOT / "README.md").read_text(encoding="utf-8").splitlines():
        m = re.match(r"\|\s*\[([^\]]+)\]\([^)]*\)\s*\|\s*([^|]+?)\s*\|\s*(.+?)\s*\|\s*$", line)
        if m:
            rows.append((m.group(1).strip("/"), m.group(2), m.group(3)))
    return rows


def short_note(name: str, file: str, desc: str) -> str:
    """The description's head, made to fit after 'NAME - ' on COO's DIR line."""
    desc = re.sub(r"\s*\([^)]*\)", "", desc)            # drop "(...)" asides
    desc = desc.replace("`", "").strip()
    room = room_for(file) - len(name) - len(" - ")
    head, sep, _ = desc.partition(": ")
    head = re.sub(r" for (DOS|Windows 9x|Windows 95/98/ME)$", "", head)   # the folder says it
    if sep and len(head) <= room:                       # "Floppy imaging for DOS: read, ..." -> "Floppy imaging"
        return head
    if len(desc) <= room:
        return desc
    cut = desc[: room - 3].rsplit(" ", 1)[0].rstrip(",;:")
    return cut + "..."


def platform(folder: str) -> str:
    """WIN9X if the tool's README says "Platform: Windows ...", else DOS."""
    readme = ROOT / folder / "README.md"
    text = readme.read_text(encoding="utf-8") if readme.exists() else ""
    m = re.search(r"Platform:\s*(\S+)", text)
    return "WIN9X" if m and m.group(1).lower().startswith("windows") else "DOS"


def build() -> dict:
    out: dict = {"pigeon": 1}
    for folder, name, desc in table_rows():
        bindir = ROOT / folder / "bin"
        if not bindir.is_dir():
            continue
        files = sorted(p for p in bindir.iterdir() if p.is_file())
        if not any(p.suffix.upper() in PROGRAMS for p in files):
            continue                                    # no DOS/Win9x program (e.g. a BIOS module)
        lst = out.setdefault(platform(folder), {})
        if len(files) == 1:
            f = files[0]
            lst[name] = {"url": RAW + f"{folder}/bin/{f.name}", "file": f.name.upper(),
                         "note": short_note(name, f.name, desc)}
        else:
            sub = {}
            stems = [f.stem.upper() for f in files]
            for f in files:
                key = f.stem.upper() if stems.count(f.stem.upper()) == 1 else f.name.upper()
                entry = {"url": RAW + f"{folder}/bin/{f.name}", "file": f.name.upper()}
                if f.stem.upper() == name.upper():
                    entry["note"] = short_note(key, f.name, desc)
                sub[key] = entry
            lst[name] = sub
    if len(out) == 1:
        sys.exit("MKLIST: no tools found - is README.md's table still there?")
    return out


def main() -> int:
    text = json.dumps(build(), indent=2) + "\n"
    old = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
    if "--check" in sys.argv:
        if text != old:
            print("MKLIST: BUBTOOLS.JSN is out of date - run python MKLIST.PY")
            return 1
        print("MKLIST: BUBTOOLS.JSN is up to date")
        return 0
    if len(text.encode()) > 65536:
        sys.exit("MKLIST: the list is over 64 KB, the Pigeon's limit")
    OUT.write_text(text, encoding="utf-8", newline="\n")
    tools = sum(len(v) for k, v in build().items() if k != "pigeon")
    print(f"MKLIST: BUBTOOLS.JSN written - {tools} tools, {len(text)} bytes" +
          ("" if text != old else " (unchanged)"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
