#!/usr/bin/env python3
"""Build the Hoppery curated catalog (schema v1).

Combines public data with the curated sources in Catalog/ and writes:

  Packages/HopperyKit/Sources/BrewCatalog/Resources/SeedCatalog.json   (minified, bundled with the app)
  Catalog/catalog.json                                                    (pretty, served as /v1/catalog.json)

Inputs (downloaded, or read from --cache when present):
  cask.json, formula.json                          https://formulae.brew.sh/api/
  analytics cask-install 30d, install-on-request   https://formulae.brew.sh/api/analytics/
  CaskFlow categories.json, app_identities.json    https://github.com/alielsokary/CaskFlow (MIT)
  Catalog/entries/*.json                           one curated entry per app
  Catalog/editorial.json                           featured stories and collections

The output decodes with `JSONDecoder.brew` into `CuratedCatalog` (BrewCore/Models/CuratedCatalog.swift).
Every AppID referenced by entries and editorial content must exist in the Homebrew data, and all copy is
checked against the copy rules in Catalog/README.md. Any violation fails the build.

Python 3.9+ standard library only. Run it isolated:

  python3 -I Tools/catalog-seed/build_seed.py --cache ~/.cache/hoppery-seed
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import json
import os
import re
import ssl
import sys
import tempfile
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

SCHEMA_VERSION = 1
REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_SEED_PATH = REPO_ROOT / "Packages/HopperyKit/Sources/BrewCatalog/Resources/SeedCatalog.json"
DEFAULT_CATALOG_PATH = REPO_ROOT / "Catalog/catalog.json"
DEFAULT_ENTRIES_DIR = REPO_ROOT / "Catalog/entries"
DEFAULT_EDITORIAL_PATH = REPO_ROOT / "Catalog/editorial.json"
APP_CATEGORY_SWIFT = REPO_ROOT / "Packages/HopperyKit/Sources/BrewCore/Models/AppCategory.swift"
MAX_SEED_BYTES = 1_500_000
USER_AGENT = "Hoppery-catalog-seed/1.0 (+https://github.com/alielsokary/CaskFlow attribution: MIT)"

# Cache file name -> source URL.
SOURCES: Dict[str, str] = {
    "cask.json": "https://formulae.brew.sh/api/cask.json",
    "formula.json": "https://formulae.brew.sh/api/formula.json",
    "analytics-cask-install-30d.json": "https://formulae.brew.sh/api/analytics/cask-install/30d.json",
    "analytics-install-on-request-30d.json": "https://formulae.brew.sh/api/analytics/install-on-request/30d.json",
    "caskflow-categories.json": "https://github.com/alielsokary/CaskFlow/releases/latest/download/categories.json",
    "caskflow-app_identities.json": "https://github.com/alielsokary/CaskFlow/releases/latest/download/app_identities.json",
}

# CaskFlow category keys -> Hoppery AppCategory raw values.
CASKFLOW_CATEGORY_MAP: Dict[str, str] = {
    "developerTools": "developer-tools",
    "browsers": "browsers",
    "communication": "communication",
    "productivity": "productivity",
    "utilities": "utilities",
    "designGraphics": "design",
    "audioMusic": "music-audio",
    "videoMedia": "photo-video",
    "games": "games",
    "securityPrivacy": "security",
    "financeCrypto": "finance",
    "cloudStorage": "networking",
    "scienceEducation": "education",
    "menuBar": "menu-bar",
    "officeTools": "productivity",
    "screensaverWallpaper": "utilities",
    "ai": "ai",
    "other": "other",
}

# Fallbacks when AppCategory.swift can't be read (e.g. the script runs outside the app repo).
FALLBACK_KNOWN_CATEGORIES = [
    "productivity", "developer-tools", "design", "photo-video", "music-audio", "communication", "browsers",
    "utilities", "security", "ai", "writing", "menu-bar", "games", "entertainment", "education", "finance",
    "business", "networking", "shell", "languages", "databases", "media", "other",
]
FALLBACK_APP_CATEGORIES = [
    "productivity", "developer-tools", "design", "photo-video", "music-audio", "communication", "browsers",
    "utilities", "menu-bar", "security", "ai", "writing", "entertainment", "games", "education", "finance",
    "business", "networking",
]
FALLBACK_TOOL_CATEGORIES = [
    "developer-tools", "shell", "languages", "databases", "networking", "media", "security", "utilities",
]

STORY_EYEBROWS = ["GET STARTED", "WORKFLOW", "NEW ON HOMEBREW", "FOR DEVELOPERS", "MENU BAR", "PRIVACY"]
COLLECTION_STYLES = {"shelf", "grid", "list"}

# CuratedEntry fields in Swift declaration order, with their JSON type.
ENTRY_FIELDS: List[Tuple[str, str]] = [
    ("name", "string"),
    ("subtitle", "string"),
    ("description", "string"),
    ("categories", "categories"),
    ("tags", "tags"),
    ("developer", "string"),
    ("iconURL", "url"),
    ("screenshots", "urls"),
    ("bundleIdentifier", "bundle"),
    ("isOpenSource", "bool"),
    ("editorsNote", "string"),
    ("appStoreID", "int"),
]
ENTRY_FIELD_NAMES = {name for name, _ in ENTRY_FIELDS}

NAME_MAX = 40
SUBTITLE_MAX = 30
STORY_TITLE_MAX = 48
COLLECTION_TITLE_MAX = 40
COLLECTION_SUBTITLE_MAX = 70
DESCRIPTION_MAX = 900
EDITORS_NOTE_MAX = 300
COLLECTION_SIZE = (6, 14)
STORY_APPS = (1, 3)
TAG_COUNT = (3, 6)
MIN_TINT_CONTRAST = 4.5

BANNED_RE = re.compile(
    r"(?<![\w-])("
    r"powerful(?:ly)?|seamless(?:ly)?|supercharg(?:e|es|ed|ing)|unlock(?:s|ed|ing)?|effortless(?:ly)?|"
    r"revolutionary|game[- ]chang(?:er|ers|ing)|cutting[- ]edge|robust(?:ly|ness)?|elevat(?:e|es|ing)|"
    r"unleash(?:es|ed|ing)?|all[- ]in[- ]one|next[- ]level"
    r")(?![\w-])",
    re.IGNORECASE,
)
# Translations live beside the English text as `localizations.<language>`, with the same field names.
LOCALIZATION_LANGUAGES = {"de", "fr"}
ENTRY_TEXT_FIELDS = ("subtitle", "description", "editorsNote")
STORY_TEXT_FIELDS = ("eyebrow", "title", "body")
COLLECTION_TEXT_FIELDS = ("title", "subtitle")
# German and French run longer than English; these replace the English limits for translated text.
TRANSLATION_LIMITS = {"subtitle": 34, "description": 1100, "editorsNote": 400, "story title": 60,
                      "collection title": 48, "collection subtitle": 90}
BANNED_DE_RE = re.compile(
    r"(?<![\w-])("
    r"leistungsstark\w*|nahtlos\w*|mühelos\w*|revolution\w*|bahnbrechend\w*|entfessel\w*|"
    r"all-in-one|maßgeschneidert\w*|ganzheitlich\w*|einzigartig\w*|spannend\w*|game-?changer|"
    r"auf das nächste level|nächste stufe"
    r")(?![\w-])",
    re.IGNORECASE,
)
BANNED_FR_RE = re.compile(
    r"(?<![\w-])("
    r"puissant\w*|révolutionnaire\w*|sans effort|sans accroc\w*|tout-en-un|incontournable\w*|"
    r"de pointe|boost\w*|ultime\w*|game-?changer|changer la donne|niveau supérieur"
    r")(?![\w-])",
    re.IGNORECASE,
)
BANNED_BY_LANGUAGE = {"de": BANNED_DE_RE, "fr": BANNED_FR_RE}
EMOJI_RE = re.compile(
    "[\U0001F000-\U0001FAFF\u2600-\u27BF\u2B00-\u2BFF\uFE0F\u200D\u20E3]"
)
EM_DASH = "—"
SLUG_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
TAG_RE = re.compile(r"^[a-z0-9][a-z0-9+.#-]*$")
HEX_RE = re.compile(r"^#[0-9A-Fa-f]{6}$")
BUNDLE_RE = re.compile(r"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9_-]+)+$")
ENTRY_FILE_RE = re.compile(r"^(cask|formula)-(.+)\.json$")


class Problems:
    """Collects validation errors and warnings so a run reports everything at once."""

    def __init__(self) -> None:
        self.errors: List[str] = []
        self.warnings: List[str] = []

    def error(self, where: str, message: str) -> None:
        self.errors.append(f"{where}: {message}")

    def warn(self, where: str, message: str) -> None:
        self.warnings.append(f"{where}: {message}")


def log(message: str) -> None:
    print(message, file=sys.stderr)


# MARK: - Input data


def ssl_context() -> ssl.SSLContext:
    """Default context plus the macOS system bundle: python.org builds ship without CA certificates."""
    context = ssl.create_default_context()
    for bundle in ("/etc/ssl/cert.pem", "/opt/homebrew/etc/ca-certificates/cert.pem",
                   "/usr/local/etc/ca-certificates/cert.pem"):
        if os.path.exists(bundle):
            try:
                context.load_verify_locations(cafile=bundle)
            except ssl.SSLError:
                continue
            break
    return context


def download(url: str, destination: Path) -> None:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept-Encoding": "gzip"})
    try:
        with urllib.request.urlopen(request, timeout=180, context=ssl_context()) as response:
            body = response.read()
            if response.headers.get("Content-Encoding", "").lower() == "gzip":
                body = gzip.decompress(body)
    except urllib.error.HTTPError as exc:
        raise SystemExit(f"error: download failed ({exc.code} {exc.reason}): {url}")
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise SystemExit(f"error: download failed ({exc}): {url}")
    try:
        json.loads(body)
    except ValueError as exc:
        raise SystemExit(f"error: {url} did not return valid JSON ({exc})")
    destination.parent.mkdir(parents=True, exist_ok=True)
    partial = destination.with_name(destination.name + ".part")
    partial.write_bytes(body)
    os.replace(partial, destination)


def load_inputs(cache_dir: Path, refresh: bool, offline: bool) -> Dict[str, Any]:
    data: Dict[str, Any] = {}
    for name, url in SOURCES.items():
        path = cache_dir / name
        if refresh or not path.exists():
            if offline:
                raise SystemExit(f"error: {path} is missing and --offline was given")
            log(f"Downloading {url}")
            download(url, path)
        else:
            log(f"Using cached {path}")
        try:
            data[name] = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            raise SystemExit(f"error: can't read {path} ({exc}); delete it or pass --refresh")
    return data


def parse_count(value: Any) -> int:
    if isinstance(value, int):
        return value
    try:
        return int(str(value).replace(",", ""))
    except ValueError:
        return 0


def load_category_lists() -> Tuple[List[str], List[str], List[str]]:
    """Known, app and tool category raw values, read from AppCategory.swift so they never drift."""
    try:
        source = APP_CATEGORY_SWIFT.read_text(encoding="utf-8")
    except OSError:
        return FALLBACK_KNOWN_CATEGORIES, FALLBACK_APP_CATEGORIES, FALLBACK_TOOL_CATEGORIES
    names = dict(re.findall(r'static let (\w+) = AppCategory\(rawValue: "([^"]+)"\)', source))
    if not names:
        return FALLBACK_KNOWN_CATEGORIES, FALLBACK_APP_CATEGORIES, FALLBACK_TOOL_CATEGORIES

    def static_list(list_name: str, fallback: List[str]) -> List[str]:
        match = re.search(r"static let " + list_name + r": \[AppCategory\] = \[(.*?)\]", source, re.S)
        if not match:
            return fallback
        members = re.findall(r"\.(\w+)", match.group(1))
        values = [names[m] for m in members if m in names]
        return values or fallback

    known = list(names.values())
    return known, static_list("appCategories", FALLBACK_APP_CATEGORIES), static_list("toolCategories", FALLBACK_TOOL_CATEGORIES)


# MARK: - Homebrew index


class HomebrewIndex:
    def __init__(self, casks: List[Dict[str, Any]], formulae: List[Dict[str, Any]],
                 cask_analytics: Dict[str, Any], formula_analytics: Dict[str, Any]) -> None:
        self.casks = {c["token"]: c for c in casks if isinstance(c, dict) and "token" in c}
        self.formulae = {f["name"]: f for f in formulae if isinstance(f, dict) and "name" in f}
        self.cask_rank = self._ranking(cask_analytics, "cask")
        self.formula_rank = self._ranking(formula_analytics, "formula")

    @staticmethod
    def _ranking(analytics: Dict[str, Any], key: str) -> Dict[str, Tuple[int, int]]:
        ranking: Dict[str, Tuple[int, int]] = {}
        for item in analytics.get("items", []):
            token = item.get(key)
            if isinstance(token, str) and token not in ranking:
                ranking[token] = (parse_count(item.get("number")), parse_count(item.get("count")))
        return ranking

    @staticmethod
    def artifact_kinds(cask: Dict[str, Any]) -> List[str]:
        kinds: List[str] = []
        for artifact in cask.get("artifacts") or []:
            if isinstance(artifact, dict):
                kinds.extend(k for k in artifact.keys() if k not in kinds)
        return kinds

    def is_gui_cask(self, token: str) -> bool:
        cask = self.casks.get(token)
        if cask is None or token.startswith("font-"):
            return False
        gui = {"app", "suite", "pkg", "installer", "prefpane", "qlplugin", "screen_saver"}
        return any(kind in gui for kind in self.artifact_kinds(cask))

    def app_bundle_names(self, token: str) -> List[str]:
        names: List[str] = []
        for artifact in self.casks.get(token, {}).get("artifacts") or []:
            if isinstance(artifact, dict) and "app" in artifact:
                for item in artifact["app"] or []:
                    if isinstance(item, str):
                        names.append(item.rsplit("/", 1)[-1])
        return names

    def check_app_id(self, app_id: str, where: str, problems: Problems) -> Optional[str]:
        """Returns the kind ("cask"/"formula") when the AppID exists and is usable, else records an error."""
        kind, sep, token = app_id.partition(":")
        if not sep or not token:
            problems.error(where, f"'{app_id}' is not an AppID (expected 'cask:<token>' or 'formula:<name>')")
            return None
        if token != token.lower():
            problems.error(where, f"'{app_id}' must be lowercase")
            return None
        if kind == "cask":
            package = self.casks.get(token)
        elif kind == "formula":
            package = self.formulae.get(token)
        else:
            problems.error(where, f"'{app_id}': only cask and formula IDs can be curated here")
            return None
        if package is None:
            problems.error(where, f"'{app_id}' does not exist in Homebrew's {kind} data")
            return None
        if package.get("disabled"):
            problems.error(where, f"'{app_id}' is disabled in Homebrew")
            return None
        if package.get("deprecated"):
            problems.warn(where, f"'{app_id}' is deprecated in Homebrew")
        return kind


# MARK: - Copy rules


def check_copy(text: str, where: str, problems: Problems, max_em_dashes: int = 1, language: str = "en") -> None:
    if "!" in text:
        problems.error(where, "exclamation marks are not allowed")
    emoji = EMOJI_RE.findall(text)
    if emoji:
        problems.error(where, f"emoji or pictographs are not allowed ({''.join(sorted(set(emoji)))!r})")
    banned_re = BANNED_BY_LANGUAGE.get(language, BANNED_RE)
    banned = sorted({m.group(0).lower() for m in banned_re.finditer(text)})
    if banned:
        problems.error(where, f"banned marketing words: {', '.join(banned)}")
    if text.count(EM_DASH) > max_em_dashes:
        problems.error(where, f"at most {max_em_dashes} em dash(es) allowed, found {text.count(EM_DASH)}")
    if text != text.strip():
        problems.error(where, "leading or trailing whitespace")
    if "  " in text:
        problems.error(where, "double spaces")
    if language == "de":
        if '"' in text or "”" in text or text.count("„") != text.count("“"):
            problems.error(where, "German quotes must be „…“")
        if re.search(r"\w's\b", text):
            problems.error(where, "no apostrophe before a German genitive s")
    if language == "fr":
        if '"' in text or "'" in text or "“" in text or "”" in text:
            problems.error(where, "French quotes are «\u00a0…\u00a0» and the apostrophe is ’")
        if re.search(r"«(?!\u00a0)|(?<!\u00a0)»", text):
            problems.error(where, "French quotes need a no-break space inside: «\u00a0…\u00a0»")
        if re.search(r"(?: |(?<=\w))(?:[;?]|:(?!//))", text):
            problems.error(where, "a no-break space (U+00A0) goes before : ; ? in French")


def validate_localizations(raw: Any, english: Dict[str, Any], fields: Tuple[str, ...], where: str,
                           problems: Problems, limits: Dict[str, int]) -> Optional[Dict[str, Dict[str, str]]]:
    """Checks `localizations` ({language: {field: text}}) against the English fields it translates."""
    if raw is None:
        return None
    if not isinstance(raw, dict):
        problems.error(where, "'localizations' must be an object keyed by language")
        return None
    out: Dict[str, Dict[str, str]] = {}
    for language, texts in sorted(raw.items()):
        at = f"{where} localizations.{language}"
        if language not in LOCALIZATION_LANGUAGES:
            problems.error(at, f"unknown language; known: {sorted(LOCALIZATION_LANGUAGES)}")
            continue
        if not isinstance(texts, dict):
            problems.error(at, "must be an object")
            continue
        translated: Dict[str, str] = {}
        for field, text in texts.items():
            if field not in fields:
                problems.error(at, f"unknown field '{field}'; translatable: {', '.join(fields)}")
                continue
            if field not in english:
                problems.error(at, f"'{field}' has no English text to translate")
                continue
            if not isinstance(text, str) or not text.strip():
                problems.error(f"{at} {field}", "must be a non-empty string")
                continue
            no_dash = field in ("subtitle", "title", "eyebrow")
            check_copy(text, f"{at} {field}", problems, max_em_dashes=0 if no_dash else 1, language=language)
            limit = limits.get(field)
            if limit is not None and len(text) > limit:
                problems.error(f"{at} {field}", f"{len(text)} characters, max {limit}")
            if field == "subtitle" and text.endswith("."):
                problems.error(f"{at} subtitle", "must not end with a period")
            if field == "description" and text.count("\n\n") != str(english[field]).count("\n\n"):
                problems.error(f"{at} description", "needs the same paragraphs as the English")
            translated[field] = text
        missing = [f for f in fields if f in english and f not in translated]
        if missing:
            problems.warn(at, f"not translated: {', '.join(missing)}")
        if translated:
            out[language] = translated
    return out or None


def sentence_count(text: str) -> int:
    return len([s for s in re.split(r"(?<=[.?])\s+", text.strip()) if s])


def relative_luminance(hex_color: str) -> float:
    def channel(value: int) -> float:
        c = value / 255.0
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (int(hex_color[i:i + 2], 16) for i in (1, 3, 5))
    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)


def contrast_with_white(hex_color: str) -> float:
    return 1.05 / (relative_luminance(hex_color) + 0.05)


def is_https_url(value: Any) -> bool:
    return isinstance(value, str) and re.match(r"^https://[^\s/]+\.[^\s]+$", value) is not None


# MARK: - Curated entries


def validate_entry(kind: str, raw: Dict[str, Any], where: str, problems: Problems,
                   known: List[str], app_cats: List[str], tool_cats: List[str]) -> Dict[str, Any]:
    entry: Dict[str, Any] = {}
    for key in raw:
        if key in ("id", "localizations") or key.startswith("_"):
            continue
        if key not in ENTRY_FIELD_NAMES:
            problems.error(where, f"unknown field '{key}' (prefix it with '_' if it is workflow metadata)")

    for name, kind_of_value in ENTRY_FIELDS:
        if name not in raw or raw[name] is None:
            continue
        value = raw[name]
        field = f"{where} {name}"
        if kind_of_value == "string":
            if not isinstance(value, str) or not value.strip():
                problems.error(field, "must be a non-empty string")
                continue
            check_copy(value, field, problems)
        elif kind_of_value == "bool":
            if not isinstance(value, bool):
                problems.error(field, "must be true or false")
                continue
        elif kind_of_value == "int":
            if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
                problems.error(field, "must be a positive integer")
                continue
        elif kind_of_value == "url":
            if not is_https_url(value):
                problems.error(field, "must be an https URL")
                continue
        elif kind_of_value == "urls":
            if not isinstance(value, list) or not all(is_https_url(u) for u in value):
                problems.error(field, "must be a list of https URLs")
                continue
            if len(set(value)) != len(value):
                problems.error(field, "contains duplicates")
        elif kind_of_value == "bundle":
            if not isinstance(value, str) or not BUNDLE_RE.match(value):
                problems.error(field, "must be a reverse-DNS bundle identifier")
                continue
        elif kind_of_value == "categories":
            if not isinstance(value, list) or not value or not all(isinstance(c, str) for c in value):
                problems.error(field, "must be a non-empty list of category raw values")
                continue
            unknown = [c for c in value if c not in known]
            if unknown:
                problems.error(field, f"unknown categories {unknown}; known: {', '.join(known)}")
                continue
            if len(set(value)) != len(value):
                problems.error(field, "contains duplicates")
            primary_pool = app_cats if kind == "cask" else tool_cats
            if value[0] not in primary_pool:
                problems.error(field, f"primary category '{value[0]}' is not browsable for "
                                      f"{'apps' if kind == 'cask' else 'command line tools'} "
                                      f"({', '.join(primary_pool)})")
        elif kind_of_value == "tags":
            if not isinstance(value, list) or not all(isinstance(t, str) for t in value):
                problems.error(field, "must be a list of strings")
                continue
            if not TAG_COUNT[0] <= len(value) <= TAG_COUNT[1]:
                problems.error(field, f"needs {TAG_COUNT[0]}-{TAG_COUNT[1]} tags, found {len(value)}")
            bad = [t for t in value if not TAG_RE.match(t)]
            if bad:
                problems.error(field, f"tags must be lowercase words joined by '-': {bad}")
            if len(set(value)) != len(value):
                problems.error(field, "contains duplicates")
        entry[name] = value

    name = entry.get("name")
    if isinstance(name, str):
        if len(name) > NAME_MAX:
            problems.error(f"{where} name", f"{len(name)} characters, max {NAME_MAX}: {name!r}")
        if EM_DASH in name:
            problems.error(f"{where} name", "must not contain an em dash")

    subtitle = entry.get("subtitle")
    if isinstance(subtitle, str):
        if len(subtitle) > SUBTITLE_MAX:
            problems.error(f"{where} subtitle", f"{len(subtitle)} characters, max {SUBTITLE_MAX}: {subtitle!r}")
        if subtitle.endswith("."):
            problems.error(f"{where} subtitle", "must not end with a period")
        if EM_DASH in subtitle:
            problems.error(f"{where} subtitle", "must not contain an em dash")
    else:
        problems.warn(where, "no subtitle")

    description = entry.get("description")
    if isinstance(description, str):
        paragraphs = description.split("\n\n")
        if len(description) > DESCRIPTION_MAX:
            problems.error(f"{where} description", f"{len(description)} characters, max {DESCRIPTION_MAX}")
        if not 1 <= len(paragraphs) <= 3 or any(not p.strip() or "\n" in p for p in paragraphs):
            problems.error(f"{where} description", "use 1-3 paragraphs separated by one blank line")
    else:
        problems.warn(where, "no description")

    note = entry.get("editorsNote")
    if isinstance(note, str) and len(note) > EDITORS_NOTE_MAX:
        problems.error(f"{where} editorsNote", f"{len(note)} characters, max {EDITORS_NOTE_MAX}")
    if "developer" not in entry:
        problems.warn(where, "no developer")
    localizations = validate_localizations(raw.get("localizations"), entry, ENTRY_TEXT_FIELDS, where, problems,
                                           TRANSLATION_LIMITS)
    if localizations:
        entry["localizations"] = localizations
    return entry


def load_entries(entries_dir: Path, index: HomebrewIndex, problems: Problems, known: List[str],
                 app_cats: List[str], tool_cats: List[str]) -> Dict[str, Dict[str, Any]]:
    entries: Dict[str, Dict[str, Any]] = {}
    if not entries_dir.is_dir():
        problems.error(str(entries_dir), "entries directory not found")
        return entries
    for path in sorted(entries_dir.glob("*.json")):
        where = f"entries/{path.name}"
        match = ENTRY_FILE_RE.match(path.name)
        if not match:
            problems.error(where, "file name must be '<cask|formula>-<token>.json'")
            continue
        expected_id = f"{match.group(1)}:{match.group(2)}"
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            problems.error(where, f"invalid JSON ({exc})")
            continue
        if not isinstance(raw, dict):
            problems.error(where, "must contain a JSON object")
            continue
        app_id = raw.get("id")
        if app_id != expected_id:
            problems.error(where, f"'id' must be '{expected_id}' to match the file name (found {app_id!r})")
            continue
        kind = index.check_app_id(app_id, where, problems)
        if kind is None:
            continue
        if kind == "cask":
            token = app_id.split(":", 1)[1]
            if token.startswith("font-"):
                problems.error(where, "fonts are not curated")
        entries[app_id] = validate_entry(kind, raw, where, problems, known, app_cats, tool_cats)
    return entries


# MARK: - Editorial


def validate_app_list(apps: Any, where: str, index: HomebrewIndex, problems: Problems,
                      bounds: Tuple[int, int]) -> Tuple[List[str], bool, List[str]]:
    """Returns (apps, contains a formula, the subset of apps that are valid AppIDs)."""
    if not isinstance(apps, list) or not all(isinstance(a, str) for a in apps):
        problems.error(where, "'apps' must be a list of AppID strings")
        return [], False, []
    if not bounds[0] <= len(apps) <= bounds[1]:
        problems.error(where, f"needs {bounds[0]}-{bounds[1]} apps, found {len(apps)}")
    if len(set(apps)) != len(apps):
        problems.error(where, "'apps' contains duplicates")
    has_formula = False
    valid: List[str] = []
    for app_id in apps:
        kind = index.check_app_id(app_id, where, problems)
        has_formula = has_formula or kind == "formula"
        if kind is not None:
            valid.append(app_id)
    return list(apps), has_formula, valid


def load_editorial(path: Path, index: HomebrewIndex, entries: Dict[str, Dict[str, Any]],
                   problems: Problems) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]]]:
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        problems.error(str(path), f"can't read editorial file ({exc})")
        return [], []
    if not isinstance(raw, dict):
        problems.error(str(path), "must contain a JSON object with 'stories' and 'collections'")
        return [], []

    stories: List[Dict[str, Any]] = []
    seen_ids: set = set()
    for i, story in enumerate(raw.get("stories") or []):
        where = f"editorial stories[{i}]"
        if not isinstance(story, dict):
            problems.error(where, "must be an object")
            continue
        unknown = [k for k in story if not k.startswith("_") and k not in
                   {"id", "eyebrow", "title", "body", "apps", "imageURL", "tint", "requiresFormulae", "localizations"}]
        if unknown:
            problems.error(where, f"unknown fields {unknown}")
        story_id = story.get("id")
        if not isinstance(story_id, str) or not SLUG_RE.match(story_id):
            problems.error(where, "'id' must be a lowercase slug")
        elif story_id in seen_ids:
            problems.error(where, f"duplicate id '{story_id}'")
        seen_ids.add(story_id)
        where = f"story '{story_id}'"
        eyebrow, title, body = story.get("eyebrow"), story.get("title"), story.get("body")
        if eyebrow not in STORY_EYEBROWS:
            problems.error(where, f"eyebrow must be one of {STORY_EYEBROWS}")
        if not isinstance(title, str) or not title:
            problems.error(where, "'title' is required")
        else:
            check_copy(title, f"{where} title", problems, max_em_dashes=0)
            if len(title) > STORY_TITLE_MAX:
                problems.error(where, f"title has {len(title)} characters, max {STORY_TITLE_MAX}")
        if body is not None:
            if not isinstance(body, str) or not body:
                problems.error(where, "'body' must be a non-empty string")
            else:
                check_copy(body, f"{where} body", problems)
                if not 1 <= sentence_count(body) <= 2:
                    problems.error(where, "body must be 1-2 sentences")
        apps, has_formula, valid_apps = validate_app_list(story.get("apps"), where, index, problems, STORY_APPS)
        requires_formulae = story.get("requiresFormulae", False)
        if not isinstance(requires_formulae, bool):
            problems.error(where, "'requiresFormulae' must be a boolean")
        elif has_formula and not requires_formulae:
            problems.error(where, "features command line tools, so 'requiresFormulae' must be true")
        tint = story.get("tint")
        if tint is not None:
            if not isinstance(tint, str) or not HEX_RE.match(tint):
                problems.error(where, "'tint' must be a #RRGGBB hex color")
            elif contrast_with_white(tint) < MIN_TINT_CONTRAST:
                problems.error(where, f"tint {tint} contrast with white text is "
                                      f"{contrast_with_white(tint):.2f}:1, needs {MIN_TINT_CONTRAST}:1")
        image_url = story.get("imageURL")
        if image_url is not None and not is_https_url(image_url):
            problems.error(where, "'imageURL' must be an https URL")
        for app_id in valid_apps:
            if app_id not in entries:
                problems.warn(where, f"{app_id} has no curated entry")
        out = {"id": story_id, "eyebrow": eyebrow, "title": title}
        if body is not None:
            out["body"] = body
        out["apps"] = apps
        if image_url is not None:
            out["imageURL"] = image_url
        if tint is not None:
            out["tint"] = tint.upper()
        if requires_formulae:
            out["requiresFormulae"] = True
        english = {k: v for k, v in (("eyebrow", eyebrow), ("title", title), ("body", body)) if v is not None}
        localizations = validate_localizations(story.get("localizations"), english, STORY_TEXT_FIELDS, where,
                                               problems, {"title": TRANSLATION_LIMITS["story title"]})
        if localizations:
            out["localizations"] = localizations
        stories.append(out)

    collections: List[Dict[str, Any]] = []
    seen_ids = set()
    for i, collection in enumerate(raw.get("collections") or []):
        where = f"editorial collections[{i}]"
        if not isinstance(collection, dict):
            problems.error(where, "must be an object")
            continue
        unknown = [k for k in collection if not k.startswith("_") and k not in
                   {"id", "title", "subtitle", "apps", "style", "requiresFormulae", "localizations"}]
        if unknown:
            problems.error(where, f"unknown fields {unknown}")
        collection_id = collection.get("id")
        if not isinstance(collection_id, str) or not SLUG_RE.match(collection_id):
            problems.error(where, "'id' must be a lowercase slug")
        elif collection_id in seen_ids:
            problems.error(where, f"duplicate id '{collection_id}'")
        seen_ids.add(collection_id)
        where = f"collection '{collection_id}'"
        title, subtitle = collection.get("title"), collection.get("subtitle")
        if not isinstance(title, str) or not title:
            problems.error(where, "'title' is required")
        else:
            check_copy(title, f"{where} title", problems, max_em_dashes=0)
            if len(title) > COLLECTION_TITLE_MAX:
                problems.error(where, f"title has {len(title)} characters, max {COLLECTION_TITLE_MAX}")
        if subtitle is not None:
            if not isinstance(subtitle, str) or not subtitle:
                problems.error(where, "'subtitle' must be a non-empty string")
            else:
                check_copy(subtitle, f"{where} subtitle", problems, max_em_dashes=0)
                if len(subtitle) > COLLECTION_SUBTITLE_MAX:
                    problems.error(where, f"subtitle has {len(subtitle)} characters, max {COLLECTION_SUBTITLE_MAX}")
        style = collection.get("style", "shelf")
        if style not in COLLECTION_STYLES:
            problems.error(where, f"style must be one of {sorted(COLLECTION_STYLES)}")
        apps, has_formula, valid_apps = validate_app_list(collection.get("apps"), where, index, problems,
                                                          COLLECTION_SIZE)
        requires_formulae = collection.get("requiresFormulae", False)
        if not isinstance(requires_formulae, bool):
            problems.error(where, "'requiresFormulae' must be a boolean")
        elif has_formula and not requires_formulae:
            problems.error(where, "contains command line tools, so 'requiresFormulae' must be true")
        for app_id in valid_apps:
            if app_id not in entries:
                problems.warn(where, f"{app_id} has no curated entry")
        out = {"id": collection_id, "title": title}
        if subtitle is not None:
            out["subtitle"] = subtitle
        out["apps"] = apps
        out["style"] = style
        if requires_formulae:
            out["requiresFormulae"] = True
        english = {k: v for k, v in (("title", title), ("subtitle", subtitle)) if v is not None}
        localizations = validate_localizations(collection.get("localizations"), english, COLLECTION_TEXT_FIELDS,
                                               where, problems, {"title": TRANSLATION_LIMITS["collection title"],
                                                                 "subtitle": TRANSLATION_LIMITS["collection subtitle"]})
        if localizations:
            out["localizations"] = localizations
        collections.append(out)

    if not stories:
        problems.warn(str(path), "no stories")
    if not collections:
        problems.warn(str(path), "no collections")
    return stories, collections


# MARK: - CaskFlow


def build_categories(caskflow: Dict[str, Any], index: HomebrewIndex, problems: Problems) -> Dict[str, List[str]]:
    categories: Dict[str, List[str]] = {}
    unmapped: Dict[str, int] = {}
    for token, assignment in (caskflow.get("tokenToCategory") or {}).items():
        if token not in index.casks or not isinstance(assignment, dict):
            continue
        keys = [assignment.get("primary")] + list(assignment.get("secondary") or [])
        mapped: List[str] = []
        for key in keys:
            if not isinstance(key, str):
                continue
            value = CASKFLOW_CATEGORY_MAP.get(key)
            if value is None:
                unmapped[key] = unmapped.get(key, 0) + 1
                continue
            if value not in mapped:
                mapped.append(value)
        if not mapped:
            mapped = ["other"]
        categories[f"cask:{token}"] = mapped
    for key, count in sorted(unmapped.items()):
        problems.warn("CaskFlow", f"category '{key}' has no Hoppery mapping ({count} casks); add it to CASKFLOW_CATEGORY_MAP")
    return categories


def build_bundle_identifiers(caskflow: Dict[str, Any], identities: Dict[str, Any],
                             index: HomebrewIndex) -> Tuple[Dict[str, str], Dict[str, int]]:
    """Bundle IDs read from the actual app bundles (CaskFlow), with `uninstall.quit` as a fallback."""
    per_token: Dict[str, List[Dict[str, Any]]] = {}
    for token, record in (identities.get("casks") or {}).items():
        if isinstance(record, dict) and isinstance(record.get("apps"), list):
            per_token[token] = record["apps"]
    for token, apps in (caskflow.get("appIdentities") or {}).items():
        if token not in per_token and isinstance(apps, list):
            per_token[token] = apps

    result: Dict[str, str] = {}
    stats = {"caskflow": 0, "uninstall-quit": 0}
    for token in index.casks:
        candidates = [a for a in per_token.get(token, [])
                      if isinstance(a, dict) and isinstance(a.get("bundleIdentifier"), str)
                      and BUNDLE_RE.match(a["bundleIdentifier"])
                      and not a["bundleIdentifier"].startswith("com.apple.")]
        if candidates:
            names = index.app_bundle_names(token)
            chosen = next((a for a in candidates if a.get("bundleName") in names), candidates[0])
            result[f"cask:{token}"] = chosen["bundleIdentifier"]
            stats["caskflow"] += 1
            continue
        if "app" not in index.artifact_kinds(index.casks[token]):
            continue
        quit_ids: List[str] = []
        for artifact in index.casks[token].get("artifacts") or []:
            if not isinstance(artifact, dict) or "uninstall" not in artifact:
                continue
            for stanza in artifact["uninstall"] or []:
                if not isinstance(stanza, dict):
                    continue
                value = stanza.get("quit")
                for bundle_id in ([value] if isinstance(value, str) else value or []):
                    if (isinstance(bundle_id, str) and BUNDLE_RE.match(bundle_id)
                            and not bundle_id.startswith("com.apple.") and bundle_id not in quit_ids):
                        quit_ids.append(bundle_id)
        if len(quit_ids) == 1:
            result[f"cask:{token}"] = quit_ids[0]
            stats["uninstall-quit"] += 1
    return result, stats


def build_icon_tokens(caskflow: Dict[str, Any], index: HomebrewIndex) -> List[str]:
    tokens = caskflow.get("iconTokens") or []
    return sorted({t for t in tokens if isinstance(t, str) and t in index.casks})


# MARK: - Output


def todo_list(index: HomebrewIndex, entries: Dict[str, Dict[str, Any]], limit: int) -> List[Dict[str, Any]]:
    """Most installed packages without a curated entry: candidates for hand-written entries."""
    todo: List[Dict[str, Any]] = []
    casks = sorted(index.cask_rank.items(), key=lambda item: item[1][0])
    for token, (rank, count) in casks:
        cask = index.casks.get(token)
        if (cask is None or cask.get("disabled") or not index.is_gui_cask(token)
                or f"cask:{token}" in entries):
            continue
        todo.append({"id": f"cask:{token}", "rank": rank, "installs30d": count,
                     "name": (cask.get("name") or [token])[0], "desc": cask.get("desc"),
                     "homepage": cask.get("homepage")})
        if len(todo) >= limit:
            break
    formulae = sorted(index.formula_rank.items(), key=lambda item: item[1][0])
    added = 0
    for name, (rank, count) in formulae:
        formula = index.formulae.get(name)
        if formula is None or formula.get("disabled") or f"formula:{name}" in entries:
            continue
        todo.append({"id": f"formula:{name}", "rank": rank, "installs30d": count, "name": name,
                     "desc": formula.get("desc"), "homepage": formula.get("homepage")})
        added += 1
        if added >= limit:
            break
    return todo


def generated_at() -> str:
    epoch = os.environ.get("SOURCE_DATE_EPOCH")
    moment = (dt.datetime.fromtimestamp(int(epoch), tz=dt.timezone.utc) if epoch and epoch.isdigit()
              else dt.datetime.now(tz=dt.timezone.utc))
    return moment.replace(microsecond=0).strftime("%Y-%m-%dT%H:%M:%SZ")


def write_atomically(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    partial = path.with_name(path.name + ".part")
    partial.write_text(text, encoding="utf-8")
    os.replace(partial, path)


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Build the Hoppery seed catalog.")
    parser.add_argument("--cache", type=Path,
                        help="directory for downloaded inputs; existing files are reused (default: temporary, always download)")
    parser.add_argument("--refresh", action="store_true", help="download inputs even if they are cached")
    parser.add_argument("--offline", action="store_true", help="never download; fail if a cached input is missing")
    parser.add_argument("--entries", type=Path, default=DEFAULT_ENTRIES_DIR, help="curated entries directory")
    parser.add_argument("--editorial", type=Path, default=DEFAULT_EDITORIAL_PATH, help="editorial JSON file")
    parser.add_argument("--seed-output", type=Path, default=DEFAULT_SEED_PATH, help="minified seed catalog path")
    parser.add_argument("--catalog-output", type=Path, default=DEFAULT_CATALOG_PATH, help="pretty catalog path")
    parser.add_argument("--check", action="store_true", help="validate only; don't write outputs")
    parser.add_argument("--todo", type=Path, help="write the most installed uncurated apps and tools to this JSON file")
    parser.add_argument("--todo-limit", type=int, default=50, help="items per kind in --todo (default 50)")
    parser.add_argument("--max-seed-bytes", type=int, default=MAX_SEED_BYTES, help="size budget for the seed")
    parser.add_argument("--strict", action="store_true", help="treat warnings as errors")
    args = parser.parse_args(argv)

    if args.cache is not None:
        args.cache.mkdir(parents=True, exist_ok=True)
        data = load_inputs(args.cache, args.refresh, args.offline)
    else:
        if args.offline:
            raise SystemExit("error: --offline needs --cache")
        with tempfile.TemporaryDirectory(prefix="hoppery-seed-") as tmp:
            data = load_inputs(Path(tmp), refresh=True, offline=False)

    problems = Problems()
    known, app_cats, tool_cats = load_category_lists()
    index = HomebrewIndex(data["cask.json"], data["formula.json"],
                          data["analytics-cask-install-30d.json"], data["analytics-install-on-request-30d.json"])
    caskflow = data["caskflow-categories.json"]
    identities = data["caskflow-app_identities.json"]
    if caskflow.get("version") != 2:
        problems.warn("CaskFlow", f"categories.json version {caskflow.get('version')!r}; this script expects 2")

    entries = load_entries(args.entries, index, problems, known, app_cats, tool_cats)
    stories, collections = load_editorial(args.editorial, index, entries, problems)
    categories = build_categories(caskflow, index, problems)
    bundle_ids, bundle_stats = build_bundle_identifiers(caskflow, identities, index)
    icon_tokens = build_icon_tokens(caskflow, index)

    # Curated values win over the bulk data, so both views of an app agree.
    for app_id, entry in entries.items():
        if entry.get("categories"):
            categories[app_id] = list(entry["categories"])
        if entry.get("bundleIdentifier"):
            bundle_ids[app_id] = entry["bundleIdentifier"]

    for message in problems.warnings:
        log(f"warning: {message}")
    if problems.errors or (args.strict and problems.warnings):
        for message in problems.errors:
            log(f"error: {message}")
        log(f"\n{len(problems.errors)} error(s), {len(problems.warnings)} warning(s). Nothing was written.")
        return 1

    catalog = {
        "schemaVersion": SCHEMA_VERSION,
        "generatedAt": generated_at(),
        "apps": {key: entries[key] for key in sorted(entries)},
        "categories": {key: categories[key] for key in sorted(categories)},
        "bundleIdentifiers": {key: bundle_ids[key] for key in sorted(bundle_ids)},
        "iconTokens": icon_tokens,
        "collections": collections,
        "stories": stories,
    }
    seed_text = json.dumps(catalog, ensure_ascii=False, separators=(",", ":"))
    pretty_text = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    seed_bytes = len(seed_text.encode("utf-8"))
    if seed_bytes > args.max_seed_bytes:
        log(f"error: SeedCatalog.json would be {seed_bytes:,} bytes, over the {args.max_seed_bytes:,} byte budget")
        return 1

    if args.todo is not None:
        write_atomically(args.todo, json.dumps(todo_list(index, entries, args.todo_limit), ensure_ascii=False, indent=2) + "\n")
        log(f"Wrote {args.todo}")

    cask_entries = sum(1 for k in entries if k.startswith("cask:"))
    log(f"Curated entries: {len(entries)} ({cask_entries} casks, {len(entries) - cask_entries} formulae)")
    log(f"Stories: {len(stories)}, collections: {len(collections)}")
    log(f"Categories: {len(categories)}, bundle identifiers: {len(bundle_ids)} "
        f"(CaskFlow {bundle_stats['caskflow']}, uninstall quit {bundle_stats['uninstall-quit']}), "
        f"icon tokens: {len(icon_tokens)}")
    log(f"SeedCatalog.json: {seed_bytes:,} bytes minified")
    if args.check:
        log("Check passed (--check: nothing written).")
        return 0
    write_atomically(args.seed_output, seed_text)
    write_atomically(args.catalog_output, pretty_text)
    log(f"Wrote {args.seed_output}")
    log(f"Wrote {args.catalog_output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
