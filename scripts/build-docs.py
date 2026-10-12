#!/usr/bin/env python3
"""Build the user-docs site for GitHub Pages (docs/10 §7, pages.yml).

    python3 scripts/build-docs.py --out build/site [--appcast path/to/appcast.xml]

- Renders every Markdown page in site/ to standalone HTML with a shared stylesheet and nav.
- Generates the configuration reference from Schema/magictouch-config.schema.json.
- Publishes the schema at <out>/schema/v1.json (the "$schema" URL configs use).
- Copies the appcast to <out>/appcast.xml when --appcast is given.

Python 3 standard library only. Exits nonzero on any error.
"""

from __future__ import annotations

import argparse
import html
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "site"
SCHEMA = ROOT / "Schema" / "magictouch-config.schema.json"
SCHEMA_URL = "https://neriat.github.io/magic-touch/schema/v1.json"

# Nav order: (file stem, label).
PAGES = [
    ("index", "Home"),
    ("getting-started", "Getting started"),
    ("config-reference", "Config reference"),
    ("mtctl", "mtctl"),
    ("faq", "FAQ"),
]


class BuildError(Exception):
    pass


# ---------------------------------------------------------------------------------------------
# Config reference from the JSON Schema
# ---------------------------------------------------------------------------------------------


class SchemaDoc:
    def __init__(self, schema: dict):
        self.schema = schema
        self.defs: dict = schema.get("$defs") or schema.get("definitions") or {}

    def resolve(self, node: dict) -> tuple[str | None, dict]:
        ref = node.get("$ref")
        if not ref:
            return None, node
        name = ref.split("/")[-1]
        if name not in self.defs:
            raise BuildError(f"schema: unresolved $ref {ref}")
        return name, self.defs[name]

    # A short type description for a table cell, in Markdown.
    def type_of(self, node: dict) -> str:
        if "$ref" in node:
            name = node["$ref"].split("/")[-1]
            if name not in self.defs:
                raise BuildError(f"schema: unresolved $ref {node['$ref']}")
            return f"[{name}](#def-{name})"
        if "const" in node:
            return f"`{json.dumps(node['const'])}`"
        if "enum" in node:
            return " \\| ".join(f"`{json.dumps(v)}`" for v in node["enum"])
        if "oneOf" in node or "anyOf" in node:
            parts = [self.type_of(n) for n in node.get("oneOf") or node.get("anyOf")]
            return " or ".join(parts)
        t = node.get("type")
        if t == "array":
            items = node.get("items", {})
            return f"array of {self.type_of(items)}" if items else "array"
        if isinstance(t, list):
            return " or ".join(f"{x}" for x in t)
        if t == "object" and "properties" in node:
            return "object (below)"
        return t or "any"

    @staticmethod
    def constraints(node: dict) -> str:
        bits = []
        for key, label in (("minimum", "≥"), ("maximum", "≤"), ("exclusiveMinimum", ">"), ("exclusiveMaximum", "<")):
            if key in node:
                bits.append(f"{label} {node[key]}")
        if "minLength" in node:
            bits.append(f"min length {node['minLength']}")
        if "pattern" in node:
            bits.append(f"pattern `{node['pattern']}`")
        if "default" in node:
            bits.append(f"default `{json.dumps(node['default'])}`")
        if "format" in node:
            bits.append(f"format {node['format']}")
        return ", ".join(bits)

    def properties_table(self, node: dict, nested: list[tuple[str, dict]], prefix: str = "") -> list[str]:
        props: dict = node.get("properties", {})
        if not props:
            return []
        required = set(node.get("required", []))
        lines = ["| Key | Type | Required | Notes |", "|---|---|---|---|"]
        for key, prop in props.items():
            notes = []
            if prop.get("description"):
                notes.append(prop["description"])
            c = self.constraints(prop)
            if c:
                notes.append(c)
            # Inline objects get their own sub-table.
            if prop.get("type") == "object" and "properties" in prop:
                nested.append((f"{prefix}{key}", prop))
            elif prop.get("type") == "array" and isinstance(prop.get("items"), dict) and "properties" in prop["items"]:
                nested.append((f"{prefix}{key}[]", prop["items"]))
            lines.append(
                f"| `{key}` | {self.type_of(prop)} | {'yes' if key in required else ''} | "
                + " ".join(n.replace("|", "\\|").replace("\n", " ") for n in notes)
                + " |"
            )
        if node.get("additionalProperties") is False:
            lines.append("")
            lines.append("No other keys are allowed.")
        return lines

    def object_section(self, node: dict, level: int, prefix: str = "") -> list[str]:
        out: list[str] = []
        nested: list[tuple[str, dict]] = []
        out += self.properties_table(node, nested, prefix)
        for path, sub in nested:
            out += ["", f"{'#' * level} `{path}`", ""]
            if sub.get("description"):
                out += [sub["description"], ""]
            out += self.object_section(sub, level + 1, f"{path}.")
        return out

    @staticmethod
    def discriminator(variant: dict) -> str | None:
        t = variant.get("properties", {}).get("type", {})
        return t.get("const") if isinstance(t, dict) else None

    def variants_section(self, node: dict, level: int) -> list[str]:
        """A oneOf: list plain values first, then each discriminated object variant."""
        out: list[str] = []
        variants = node.get("oneOf") or node.get("anyOf") or []
        plain = []
        objects = []
        for v in variants:
            if "$ref" in v:
                plain.append(self.type_of(v))
            elif "enum" in v:
                plain.append(", ".join(f"`{json.dumps(x)}`" for x in v["enum"]))
            elif "const" in v:
                plain.append(f"`{json.dumps(v['const'])}`")
            elif v.get("type") == "object":
                objects.append(v)
            else:
                plain.append(self.type_of(v))
        if plain:
            out += ["One of these plain values: " + "; ".join(plain) + ".", ""]
        if objects:
            names = [self.discriminator(o) for o in objects]
            if all(names):
                out += ["Objects are told apart by `type`: " + ", ".join(f"`{n}`" for n in dict.fromkeys(names)) + ".", ""]
            for i, obj in enumerate(objects):
                name = self.discriminator(obj) or ("Object form" if len(objects) == 1 else f"Object form {i + 1}")
                out += [f"{'#' * level} `{name}`" if self.discriminator(obj) else f"{'#' * level} {name}", ""]
                if obj.get("description"):
                    out += [obj["description"], ""]
                props = {k: v for k, v in obj.get("properties", {}).items()}
                if list(props) == ["type"]:
                    out += [f"`{{\"type\": \"{name}\"}}` — no other keys.", ""]
                    continue
                out += self.object_section(obj, level + 1, "")
                out.append("")
        return out

    def definition(self, name: str, node: dict) -> list[str]:
        out = [f'<a id="def-{name}"></a>', "", f"### {name}", ""]
        if node.get("description"):
            out += [node["description"], ""]
        if "oneOf" in node or "anyOf" in node:
            out += self.variants_section(node, 4)
        elif node.get("type") == "object" or "properties" in node:
            out += self.object_section(node, 4, "")
        else:
            desc = self.type_of(node)
            c = self.constraints(node)
            out += [f"Type: {desc}" + (f" ({c})" if c else "") + ".", ""]
            if node.get("type") == "array" and "items" in node:
                pass
        out.append("")
        return out

    def render(self) -> str:
        s = self.schema
        out = [
            "---",
            "title: Configuration reference",
            "---",
            "",
            "# Configuration reference",
            "",
            "_Generated from [`schema/v1.json`](schema/v1.json) "
            "(`Schema/magictouch-config.schema.json`). Do not edit by hand._",
            "",
        ]
        if s.get("description"):
            out += [f"The config file is {s['description']}", ""]
        out += [
            f"Point `\"$schema\"` at `{s.get('$id', SCHEMA_URL)}` so editors autocomplete and check the file. "
            "Run `mtctl validate` to check a file, including conflicts with built-in trackpad gestures. "
            "For a commented example of every gesture and action, see "
            "[`config.example.jsonc`](https://github.com/neriat/magic-touch/blob/main/config.example.jsonc).",
            "",
            "## Top level",
            "",
        ]
        out += self.object_section(s, 3, "")
        out += ["", "## Definitions", ""]
        # Most useful first, then the rest alphabetically.
        first = ["rule", "trigger", "gesture", "action", "systemCommand", "zone", "profile", "settings", "thresholds"]
        order = [n for n in first if n in self.defs] + sorted(n for n in self.defs if n not in first)
        out += ["Jump to: " + " · ".join(f"[{n}](#def-{n})" for n in order), ""]
        for name in order:
            out += self.definition(name, self.defs[name])
        return "\n".join(out).rstrip() + "\n"


# ---------------------------------------------------------------------------------------------
# Minimal Markdown → HTML
# ---------------------------------------------------------------------------------------------


def slugify(text: str) -> str:
    text = re.sub(r"<[^>]+>", "", text)
    text = re.sub(r"[`*_]", "", text).lower()
    text = re.sub(r"[^\w\- ]", "", text)
    return re.sub(r"[\s]+", "-", text.strip())


def inline(text: str) -> str:
    """Inline Markdown: code spans, links, bold, italics. Raw <a id> anchors pass through."""
    placeholders: list[str] = []

    def keep(fragment: str) -> str:
        placeholders.append(fragment)
        return f"\x00{len(placeholders) - 1}\x00"

    # Escaped pipes from tables (also inside code spans).
    text = text.replace("\\|", "\x01")
    # Code spans first (their content is literal).
    text = re.sub(r"`([^`]+)`", lambda m: keep(f"<code>{html.escape(m.group(1))}</code>"), text)
    # Allowed raw HTML: anchors only.
    text = re.sub(r'<a id="[\w\-]+"></a>', lambda m: keep(m.group(0)), text)
    text = html.escape(text, quote=False)

    def link(m: re.Match) -> str:
        label, href = m.group(1), m.group(2)
        return f'<a href="{html.escape(href)}">{label}</a>'

    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", text)
    text = re.sub(r"(?<![\w])_(?!\s)(.+?)(?<!\s)_(?![\w])", r"<em>\1</em>", text)
    text = re.sub(r"\x00(\d+)\x00", lambda m: placeholders[int(m.group(1))], text)
    return text.replace("\x01", "|")


def split_row(line: str) -> list[str]:
    line = line.strip()
    if line.startswith("|"):
        line = line[1:]
    if line.endswith("|") and not line.endswith("\\|"):
        line = line[:-1]
    cells, cur, i = [], "", 0
    while i < len(line):
        if line[i] == "\\" and i + 1 < len(line) and line[i + 1] == "|":
            cur += "\\|"
            i += 2
            continue
        if line[i] == "|":
            cells.append(cur.strip())
            cur = ""
        else:
            cur += line[i]
        i += 1
    cells.append(cur.strip())
    return cells


def markdown_to_html(md: str) -> tuple[str, str | None, list[tuple[int, str, str]]]:
    """Returns (html, title from front matter, headings)."""
    lines = md.split("\n")
    title = None
    if lines and lines[0].strip() == "---":
        try:
            end = lines.index("---", 1)
        except ValueError as e:
            raise BuildError("unterminated front matter") from e
        for fm in lines[1:end]:
            if fm.startswith("title:"):
                title = fm.split(":", 1)[1].strip()
        lines = lines[end + 1 :]

    out: list[str] = []
    headings: list[tuple[int, str, str]] = []
    used_ids: set[str] = set()
    i = 0
    para: list[str] = []

    def flush_para() -> None:
        if para:
            out.append(f"<p>{inline(' '.join(p.strip() for p in para))}</p>")
            para.clear()

    list_re = re.compile(r"^(\s*)([-*]|\d+\.)\s+(.*)$")
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if stripped.startswith("```"):
            flush_para()
            lang = stripped[3:].strip()
            i += 1
            code = []
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code.append(lines[i])
                i += 1
            if i >= len(lines):
                raise BuildError("unterminated code fence")
            i += 1
            cls = f' class="language-{html.escape(lang)}"' if lang else ""
            out.append(f"<pre><code{cls}>{html.escape(chr(10).join(code))}</code></pre>")
            continue
        if not stripped:
            flush_para()
            i += 1
            continue
        m = re.match(r"^(#{1,6})\s+(.*)$", stripped)
        if m:
            flush_para()
            level, text = len(m.group(1)), m.group(2)
            base = slugify(text) or "section"
            hid, n = base, 2
            while hid in used_ids:
                hid, n = f"{base}-{n}", n + 1
            used_ids.add(hid)
            headings.append((level, hid, text))
            out.append(f'<h{level} id="{hid}">{inline(text)}</h{level}>')
            i += 1
            continue
        if re.match(r'^<a id="[\w\-]+"></a>$', stripped):
            flush_para()
            out.append(stripped)
            i += 1
            continue
        if stripped.startswith("|") and i + 1 < len(lines) and re.match(r"^\s*\|?\s*:?-{3,}", lines[i + 1]):
            flush_para()
            header = split_row(stripped)
            i += 2
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                rows.append(split_row(lines[i]))
                i += 1
            t = ["<table>", "<thead><tr>" + "".join(f"<th>{inline(c)}</th>" for c in header) + "</tr></thead>", "<tbody>"]
            for r in rows:
                r = (r + [""] * len(header))[: len(header)]
                t.append("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>")
            t.append("</tbody></table>")
            out.append("\n".join(t))
            continue
        if stripped.startswith(">"):
            flush_para()
            quote = []
            while i < len(lines) and lines[i].strip().startswith(">"):
                quote.append(lines[i].strip()[1:].strip())
                i += 1
            out.append(f"<blockquote><p>{inline(' '.join(quote))}</p></blockquote>")
            continue
        lm = list_re.match(line)
        if lm and not para:
            ordered = lm.group(2)[0].isdigit()
            tag = "ol" if ordered else "ul"
            items: list[str] = []
            while i < len(lines):
                cur = lines[i]
                mm = list_re.match(cur)
                if mm and len(mm.group(1)) == 0:
                    items.append(mm.group(3))
                elif cur.strip() and (cur.startswith("  ") or (mm and len(mm.group(1)) > 0)) and items:
                    items[-1] += " " + cur.strip()
                else:
                    break
                i += 1
            out.append(f"<{tag}>" + "".join(f"<li>{inline(it)}</li>" for it in items) + f"</{tag}>")
            continue
        para.append(line)
        i += 1
    flush_para()
    return "\n".join(out), title, headings


CSS = """
:root { --bg:#ffffff; --fg:#1d1d1f; --muted:#6e6e73; --accent:#0a66d8; --border:#d2d2d7;
        --code-bg:#f5f5f7; --nav-bg:#fbfbfd; }
@media (prefers-color-scheme: dark) {
  :root { --bg:#161618; --fg:#f5f5f7; --muted:#a1a1a6; --accent:#4fa3ff; --border:#3a3a3c;
          --code-bg:#232326; --nav-bg:#1c1c1e; }
}
* { box-sizing: border-box; }
html { -webkit-text-size-adjust: 100%; }
body { margin:0; background:var(--bg); color:var(--fg);
       font: 16px/1.6 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif; }
header { background:var(--nav-bg); border-bottom:1px solid var(--border); }
header nav { max-width:860px; margin:0 auto; padding:12px 16px; display:flex; flex-wrap:wrap; gap:4px 18px;
             align-items:baseline; }
header .brand { font-weight:700; color:var(--fg); margin-right:12px; }
header a { color:var(--muted); text-decoration:none; }
header a:hover, header a.current { color:var(--accent); }
main { max-width:860px; margin:0 auto; padding:16px 16px 64px; }
h1 { font-size:2em; line-height:1.2; margin:0.6em 0 0.4em; }
h2 { margin-top:1.8em; padding-bottom:0.2em; border-bottom:1px solid var(--border); }
h3 { margin-top:1.5em; } h4 { margin-top:1.3em; }
a { color:var(--accent); }
code { font: 0.88em/1.4 ui-monospace, "SF Mono", Menlo, monospace; background:var(--code-bg);
       padding:0.1em 0.35em; border-radius:4px; overflow-wrap:anywhere; }
pre { background:var(--code-bg); padding:12px 14px; border-radius:8px; overflow-x:auto; }
pre code { background:none; padding:0; overflow-wrap:normal; }
table { border-collapse:collapse; width:100%; margin:1em 0; display:block; overflow-x:auto; }
th, td { border:1px solid var(--border); padding:6px 10px; text-align:left; vertical-align:top; }
th { background:var(--code-bg); }
blockquote { margin:1em 0; padding:0.2em 1em; border-left:3px solid var(--border); color:var(--muted); }
footer { max-width:860px; margin:0 auto; padding:24px 16px; color:var(--muted); font-size:0.9em;
         border-top:1px solid var(--border); }
"""

TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<link rel="stylesheet" href="style.css">
</head>
<body>
<header><nav><a class="brand" href="index.html">Magic Touch</a>{nav}</nav></header>
<main>
{body}
</main>
<footer>Magic Touch · MIT License · <a href="https://github.com/neriat/magic-touch">GitHub</a></footer>
</body>
</html>
"""


def render_page(stem: str, md: str) -> str:
    body, title, _ = markdown_to_html(md)
    current = ' class="current"'
    nav = "".join(
        f'<a href="{s}.html"{current if s == stem else ""}>{html.escape(label)}</a>'
        for s, label in PAGES
        if s != "index"
    )
    full_title = "Magic Touch" if stem == "index" else f"{title or stem} — Magic Touch"
    return TEMPLATE.format(title=html.escape(full_title), nav=nav, body=body)


def changelog_section(version: str) -> str | None:
    """The body of `## [version]` in CHANGELOG.md (Keep a Changelog), without its heading."""
    text = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    heading = re.compile(r"^## \[" + re.escape(version) + r"\]", re.M)
    match = heading.search(text)
    if not match:
        return None
    body = text[match.end() :].split("\n", 1)[1] if "\n" in text[match.end() :] else ""
    following = re.search(r"^## \[", body, re.M)
    if following:
        body = body[: following.start()]
    body = re.sub(r"^\[[^\]]+\]: .*$", "", body, flags=re.M)
    return body.strip() + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", default="build/site", help="output directory (default: build/site)")
    parser.add_argument("--appcast", help="an appcast.xml to publish at <out>/appcast.xml")
    parser.add_argument(
        "--release-notes",
        metavar="VERSION",
        help="print the CHANGELOG.md section for VERSION (Markdown) to stdout and exit; used by release.yml",
    )
    parser.add_argument("--html", action="store_true", help="with --release-notes: print an HTML fragment")
    args = parser.parse_args()

    if args.release_notes:
        notes = changelog_section(args.release_notes)
        if notes is None:
            print(f"build-docs: CHANGELOG.md has no [{args.release_notes}] section", file=sys.stderr)
            return 1
        print(markdown_to_html(notes)[0] if args.html else notes)
        return 0

    out = Path(args.out)
    if not out.is_absolute():
        out = ROOT / out
    try:
        schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
        if schema.get("$id") != SCHEMA_URL:
            raise BuildError(f"schema $id is {schema.get('$id')!r}, expected {SCHEMA_URL!r}")
        reference = SchemaDoc(schema).render()

        if out.exists():
            if out.resolve() in (ROOT, Path.home()) or (out / ".git").exists():
                raise BuildError(f"refusing to replace {out}; pass an output folder such as build/site")
            shutil.rmtree(out)
        (out / "schema").mkdir(parents=True)

        sources = {stem: (SITE / f"{stem}.md") for stem, _ in PAGES if stem != "config-reference"}
        for stem, path in sources.items():
            if not path.exists():
                raise BuildError(f"missing page {path.relative_to(ROOT)}")
        pages = {stem: path.read_text(encoding="utf-8") for stem, path in sources.items()}
        pages["config-reference"] = reference
        # Pages not in the nav are still built.
        for extra in sorted(SITE.glob("*.md")):
            pages.setdefault(extra.stem, extra.read_text(encoding="utf-8"))

        for stem, md in pages.items():
            (out / f"{stem}.html").write_text(render_page(stem, md), encoding="utf-8")
        (out / "config-reference.md").write_text(reference, encoding="utf-8")
        (out / "style.css").write_text(CSS.lstrip(), encoding="utf-8")
        shutil.copyfile(SCHEMA, out / "schema" / "v1.json")
        (out / ".nojekyll").write_text("", encoding="utf-8")

        if args.appcast:
            appcast = Path(args.appcast)
            if not appcast.is_file():
                raise BuildError(f"appcast not found: {appcast}")
            shutil.copyfile(appcast, out / "appcast.xml")
    except (BuildError, OSError, json.JSONDecodeError) as error:
        print(f"build-docs: error: {error}", file=sys.stderr)
        return 1

    built = sorted(p.relative_to(out).as_posix() for p in out.rglob("*") if p.is_file())
    print(f"build-docs: wrote {len(built)} files to {out}")
    for p in built:
        print(f"  {p}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
