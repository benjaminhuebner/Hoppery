#!/usr/bin/env python3
"""Writes Hoppery's Sparkle appcast, newest item first."""
import argparse
import email.utils
import plistlib
import re
import sys
from datetime import datetime
from xml.dom import minidom

EMPTY_FEED = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
    <channel>
        <title>Hoppery</title>
        <link>https://github.com/benjaminhuebner/Hoppery/releases/latest/download/appcast.xml</link>
        <description>Updates for Hoppery</description>
    </channel>
</rss>
"""
# A release's notes are English; a "## Deutsch" or "## Français" section after them holds that language's text.
LANGUAGES = {
    "de": re.compile(r"^#{1,6}[ \t]*(?:deutsch|german)[ \t#]*$", re.IGNORECASE | re.MULTILINE),
    "fr": re.compile(r"^#{1,6}[ \t]*(?:français|francais|french)[ \t#]*$", re.IGNORECASE | re.MULTILINE),
}
ENGLISH_HEADING = re.compile(r"^#{1,6}[ \t]*(?:english|englisch|anglais)[ \t#]*$", re.IGNORECASE | re.MULTILINE)
COMMENT = re.compile(r"<!--.*?-->", re.DOTALL)
ITEM_INDENT = "\n" + " " * 8
CHILD_INDENT = "\n" + " " * 12


def split_notes(body):
    """Returns {"en": …, "de": …, "fr": …}; a language without a section gets the English text."""
    text = COMMENT.sub("", body.replace("\r\n", "\n"))
    starts = sorted((match.start(), match.end(), language)
                    for language, heading in LANGUAGES.items() if (match := heading.search(text)))
    english_end = starts[0][0] if starts else len(text)
    notes = {"en": ENGLISH_HEADING.sub("", text[:english_end], count=1).strip()}
    for index, (_, end, language) in enumerate(starts):
        following = starts[index + 1][0] if index + 1 < len(starts) else len(text)
        notes[language] = text[end:following].strip()
    fallback = notes["en"] or next((value for value in notes.values() if value), "")
    return {language: notes.get(language) or fallback for language in ["en", *LANGUAGES]}


def element(doc, name, text=None, attributes=()):
    node = doc.createElement(name)
    for key, value in attributes:
        node.setAttribute(key, value)
    if text is not None:
        node.appendChild(doc.createTextNode(text))
    return node


def description(doc, language, notes):
    node = element(doc, "description", attributes=[("xml:lang", language), ("sparkle:format", "markdown")])
    # "]]>" would end the CDATA section; markdown turns the entity back into ">".
    node.appendChild(doc.createCDATASection("\n" + notes.replace("]]>", "]]&gt;") + "\n"))
    return node


def build_item(doc, info, args, notes):
    version = info["CFBundleShortVersionString"]
    minimum = info["LSMinimumSystemVersion"]
    minimum += ".0" * (2 - minimum.count("."))
    published = datetime.fromisoformat(args.published.replace("Z", "+00:00"))
    children = [element(doc, "title", f"Version {version}")]
    if notes["en"]:
        children += [description(doc, language, text) for language, text in notes.items()]
    children += [
        element(doc, "pubDate", email.utils.format_datetime(published)),
        element(doc, "sparkle:version", info["CFBundleVersion"]),
        element(doc, "sparkle:shortVersionString", version),
        element(doc, "sparkle:minimumSystemVersion", minimum),
        element(
            doc,
            "enclosure",
            attributes=[
                ("url", args.url),
                ("sparkle:edSignature", args.signature),
                ("length", str(args.length)),
                ("type", "application/octet-stream"),
            ],
        ),
    ]
    item = doc.createElement("item")
    for child in children:
        item.appendChild(doc.createTextNode(CHILD_INDENT))
        item.appendChild(child)
    item.appendChild(doc.createTextNode(ITEM_INDENT))
    return item


def add(args):
    if not args.signature or args.length <= 0:
        sys.exit("error: the update archive needs a signature and a length")
    with open(f"{args.app}/Contents/Info.plist", "rb") as file:
        info = plistlib.load(file)
    if info["CFBundleShortVersionString"] != args.expect_version:
        sys.exit(f"error: the archive holds {info['CFBundleShortVersionString']}, expected {args.expect_version}")
    with open(args.notes, encoding="utf-8") as file:
        notes = split_notes(file.read())
    doc = minidom.parse(args.appcast)
    channel = doc.getElementsByTagName("channel")[0]
    item = build_item(doc, info, args, notes)
    newest = next((n for n in channel.childNodes if n.nodeType == n.ELEMENT_NODE and n.tagName == "item"), None)
    if newest is not None:
        channel.insertBefore(item, newest)
        channel.insertBefore(doc.createTextNode(ITEM_INDENT), newest)
    else:
        closing = channel.lastChild
        channel.insertBefore(doc.createTextNode(ITEM_INDENT), closing)
        channel.insertBefore(item, closing)
    with open(args.appcast, "wb") as file:
        file.write(doc.toxml(encoding="utf-8") + b"\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    new = commands.add_parser("new", help="start an appcast without items")
    new.add_argument("appcast")
    item = commands.add_parser("add", help="put a release's item on top")
    item.add_argument("appcast")
    item.add_argument("--app", required=True, help="Hoppery.app inside the mounted update archive")
    item.add_argument("--expect-version", required=True, help="version the release tag names")
    item.add_argument("--url", required=True)
    item.add_argument("--length", required=True, type=int)
    item.add_argument("--signature", required=True, help="EdDSA signature of the update archive")
    item.add_argument("--published", required=True, help="ISO 8601 publication time")
    item.add_argument("--notes", required=True, help='markdown file; "## Deutsch" and "## Français" hold translations')
    args = parser.parse_args()
    if args.command == "new":
        with open(args.appcast, "w", encoding="utf-8") as file:
            file.write(EMPTY_FEED)
    else:
        add(args)


if __name__ == "__main__":
    main()
