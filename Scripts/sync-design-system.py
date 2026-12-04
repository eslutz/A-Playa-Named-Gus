#!/usr/bin/env python3
"""Make the exported design system usable outside the private artifact.

After unzipping the artifact's export into Design/DesignSystem, run this from
the repository root. It:

- declares UTF-8 and links tokens.css and components/bundle.css from every
  component preview, which the artifact's preview frame otherwise supplies;
- rewrites /_blob/<id> image URLs, which only the artifact serves, to the
  exported copies under assets/, using manifest.json;
- appends a prefers-color-scheme block to tokens.css, because outside the
  artifact nothing sets data-theme and the previews would stay light.

`--check` changes nothing and exits non-zero when the folder is out of sync.
"""
import argparse
import json
import re
import sys
import urllib.parse
from pathlib import Path

ROOT = Path("Design/DesignSystem")
STYLE_LINKS = '<meta charset="utf-8"><link rel="stylesheet" href="../../tokens.css"><link rel="stylesheet" href="../bundle.css">'
SYSTEM_THEME_MARKER = "/* Added by Scripts/sync-design-system.py: follow the system appearance outside the artifact. */"


def synced_tokens(text):
    text = text.split("\n" + SYSTEM_THEME_MARKER, 1)[0].rstrip("\n") + "\n"
    first = re.search(r'\[data-theme="([\w-]+)"\]', text)
    blocks = re.findall(r'^\[data-theme="([\w-]+)"\] \{\n(.*?)^\}', text, re.MULTILINE | re.DOTALL)
    extra = []
    for theme, body in blocks:
        if first and theme == first.group(1) or theme not in ("light", "dark"):
            continue
        inner = "".join("    " + line.strip() + "\n" for line in body.rstrip("\n").split("\n"))
        extra.append(f"@media (prefers-color-scheme: {theme}) {{\n  :root:not([data-theme]) {{\n{inner}  }}\n}}\n")
    return text + (SYSTEM_THEME_MARKER + "\n" + "".join(extra) if extra else "")


def blob_targets():
    manifest = json.loads((ROOT / "manifest.json").read_text())
    return {record["id"]: record["path"]
            for group in manifest.get("assetGroups", [])
            for record in group.get("files", [])}


def synced_preview(path, text, targets):
    marker, _, body = text.partition("\n")
    if not body.startswith(STYLE_LINKS):
        body = STYLE_LINKS + "\n" + body

    def rewrite(match):
        target = targets.get(match.group(1))
        if target is None or not (ROOT / target).is_file():
            raise SystemExit(f"{path}: /_blob/{match.group(1)} is not an exported file in manifest.json")
        return urllib.parse.quote(f"../../{target}")

    return marker + "\n" + re.sub(r"/_blob/([0-9a-f]{32})", rewrite, body)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="report files that are out of sync without changing them")
    args = parser.parse_args()
    for required in ("tokens.css", "manifest.json", "components/bundle.css"):
        if not (ROOT / required).is_file():
            raise SystemExit(f"missing {ROOT / required}; unzip the design system export into {ROOT} first")
    wanted = {ROOT / "tokens.css": synced_tokens((ROOT / "tokens.css").read_text())}
    targets = blob_targets()
    for path in sorted(ROOT.glob("components/*/preview.html")):
        wanted[path] = synced_preview(path, path.read_text(), targets)
    stale = [path for path, text in wanted.items() if path.read_text() != text]
    if args.check:
        for path in stale:
            print(f"out of sync: {path}")
        return 1 if stale else 0
    for path in stale:
        path.write_text(wanted[path])
        print(f"updated {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
