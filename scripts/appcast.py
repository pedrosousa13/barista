#!/usr/bin/env python3
"""Add one release to site/appcast.xml, Barista's Sparkle update feed.

Usage: scripts/appcast.py VERSION BUILD ZIP_URL "ED_SIGNATURE" LENGTH NOTES.md

The release notes go into the feed as HTML, so Sparkle's update window shows
the changelog itself rather than a web page. The newest release goes first.
Run by scripts/publish.sh; the site deploy then serves the feed at
https://barista.pedrosousa.me/appcast.xml.
"""
import email.utils
import html
import pathlib
import re
import sys
from xml.sax.saxutils import escape

FEED = pathlib.Path(__file__).resolve().parent.parent / "site" / "appcast.xml"
HEAD = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Barista</title>
    <link>https://barista.pedrosousa.me/appcast.xml</link>
    <description>Barista updates</description>
    <language>en</language>
"""
TAIL = """  </channel>
</rss>
"""
STYLE = ("<style>body{font:13px -apple-system,sans-serif;line-height:1.45;margin:0 4px}"
         "ul{padding-left:18px}li{margin:4px 0}code{font:12px ui-monospace,monospace}</style>")


def inline(text: str) -> str:
    """The bits of Markdown the notes use: **bold**, `code` and links."""
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"`(.+?)`", r"<code>\1</code>", text)
    text = re.sub(r"\[(.+?)\]\((https?://[^)]+)\)", r'<a href="\2">\1</a>', text)
    return re.sub(r"(?<![\"'>])(https?://[^\s<]+)", r'<a href="\1">\1</a>', text)


def notes_html(markdown: str) -> str:
    """Paragraphs and "- " lists, which is all release notes need."""
    out, items = [], []
    for block in re.split(r"\n\s*\n", markdown.strip()):
        lines = [line.strip() for line in block.splitlines() if line.strip()]
        if all(line.startswith("- ") for line in lines):
            items = "".join(f"<li>{inline(line[2:])}</li>" for line in lines)
            out.append(f"<ul>{items}</ul>")
        else:
            out.append(f"<p>{inline(' '.join(lines))}</p>")
    return STYLE + "".join(out)


def item(version: str, build: str, url: str, signature: str, length: str, notes: str) -> str:
    return f"""    <item>
      <title>Barista {escape(version)}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <description><![CDATA[{notes}]]></description>
      <enclosure url="{escape(url)}" length="{escape(length)}" type="application/octet-stream" sparkle:edSignature="{escape(signature)}"/>
    </item>
"""


def main() -> None:
    version, build, url, signature, length, notes_path = sys.argv[1:7]
    notes = notes_html(pathlib.Path(notes_path).read_text())
    existing = FEED.read_text() if FEED.exists() else HEAD + TAIL
    if f"<sparkle:version>{build}</sparkle:version>" in existing:
        sys.exit(f"appcast already has build {build}")
    marker = "    <language>en</language>\n"
    FEED.write_text(existing.replace(marker, marker + item(version, build, url, signature, length, notes), 1))
    print(f"appcast: added Barista {version} (build {build})")


if __name__ == "__main__":
    main()
