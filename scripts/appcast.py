#!/usr/bin/env python3
"""Add one release to site/appcast.xml, Barista's Sparkle update feed.

Usage: scripts/appcast.py VERSION BUILD ZIP_URL "ED_SIGNATURE" LENGTH NOTES_URL

The newest release goes first. Run by scripts/publish.sh; the site deploy then
serves the feed at https://barista.pedrosousa.me/appcast.xml.
"""
import email.utils
import pathlib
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


def main() -> None:
    version, build, url, signature, length, notes = sys.argv[1:7]
    item = f"""    <item>
      <title>Barista {escape(version)}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>{escape(notes)}</sparkle:releaseNotesLink>
      <enclosure url="{escape(url)}" length="{escape(length)}" type="application/octet-stream" sparkle:edSignature="{escape(signature)}"/>
    </item>
"""
    existing = FEED.read_text() if FEED.exists() else HEAD + TAIL
    if f"<sparkle:version>{build}</sparkle:version>" in existing:
        sys.exit(f"appcast already has build {build}")
    marker = "    <language>en</language>\n"
    FEED.write_text(existing.replace(marker, marker + item, 1))
    print(f"appcast: added Barista {version} (build {build})")


if __name__ == "__main__":
    main()
