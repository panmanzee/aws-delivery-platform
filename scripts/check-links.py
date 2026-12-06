#!/usr/bin/env python3
"""Fail if a relative markdown link (or image) points to a file that does not exist."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
link = re.compile(r"\[[^\]]*\]\(([^)\s]+)")
bad = []
for md in list(root.glob("*.md")) + list(root.glob("docs/**/*.md")):
    for target in link.findall(md.read_text()):
        if target.startswith(("http://", "https://", "mailto:", "#")):
            continue
        path = target.split("#")[0]
        if path and not (md.parent / path).exists():
            bad.append(f"{md.relative_to(root)}: {target}")
print("\n".join(bad) or "links ok")
sys.exit(1 if bad else 0)
