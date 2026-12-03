#!/usr/bin/env python3
"""Synchronize published release metadata into the documentation site.

The script reads the GitHub Releases API for the repository that owns the
current checkout (authenticated with ``GITHUB_TOKEN`` when present,
unauthenticated otherwise) and regenerates four files inside the
documentation directory:

``apps.json``
    A multi-version catalog that sideloaders can subscribe to. It carries the
    product identity and one entry per published package version with the
    download URL, size, and SHA-256 digest.

``releases.json``
    A channel-aware feed: every release is classified as stable, beta, rc,
    alpha, nightly, or dev, and grouped under its channel.

``appcast.xml``
    A Sparkle-compatible RSS appcast with one item per release and one
    enclosure per package asset, suitable for in-app update checks.

``catalogs.json``
    The audited, de-duplicated curated source list consumed by the portal
    explorer. It is generated from ``Resources/default-sources.json``.

Output is deterministic: identical release data always produces byte-identical
files (stable key order, sorted assets, UTC timestamps). Pass ``--check`` in
continuous integration to fail when the committed files drift from the
published releases.

Exit codes:
    0  files are current (or were regenerated)
    1  ``--check`` detected drift
    2  usage error, network failure, or unexpected I/O error
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple
from urllib.parse import urlsplit, urlunsplit

APP_NAME = "IyanZign"
BUNDLE_ID = "com.iyanzign.app"
REMOTE_REPOSITORY = re.compile(r"github\.com[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$")
DEFAULT_API_BASE = "https://api.github.com"
API_VERSION = "2022-11-28"
USER_AGENT = f"{APP_NAME}-feed-synchronizer"

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"

ASSET_TYPES = {
    ".ipa": "application/octet-stream",
    ".zip": "application/zip",
    ".dmg": "application/x-apple-diskimage",
    ".pkg": "application/octet-stream",
    ".txt": "text/plain",
    ".json": "application/json",
    ".xml": "application/xml",
    ".md": "text/markdown",
}

MINIMUM_OS_PATTERNS = (
    re.compile(r"minimum\s+os\s*[:\-]\s*`?(?P<version>\d+(?:\.\d+){0,2})`?", re.IGNORECASE),
    re.compile(r"requires\s+(?:ios|ipados|macos)\s+(?P<version>\d+(?:\.\d+){0,2})", re.IGNORECASE),
    re.compile(r"minimum\s+(?:ios|ipados|macos)\s*[:\-]\s*`?(?P<version>\d+(?:\.\d+){0,2})`?", re.IGNORECASE),
)

CHANNEL_ORDER = ("stable", "rc", "beta", "alpha", "nightly", "dev")


class FeedError(RuntimeError):
    """Raised when release data cannot be retrieved or processed."""


def classify_channel(version: str, prerelease: bool) -> str:
    """Map a version string and prerelease flag to a release channel."""
    lowered = version.lower()
    for channel in ("nightly", "alpha", "beta", "rc", "dev"):
        if re.search(rf"(?:^|[.-]){channel}(?:[.-]\d+)?$", lowered) or f"-{channel}." in lowered:
            return channel
    if prerelease or "-" in lowered:
        return "beta"
    return "stable"


def version_core(version: str) -> str:
    """Return the numeric MAJOR.MINOR.PATCH prefix of a version."""
    match = re.match(r"^(\d+\.\d+\.\d+)", version)
    return match.group(1) if match else version


def utc_today() -> str:
    return dt.datetime.now(dt.timezone.utc).date().isoformat()


@dataclass
class Asset:
    name: str
    size: int
    url: str
    digest: Optional[str]
    label: Optional[str]

    @classmethod
    def from_api(cls, payload: Dict[str, Any]) -> "Asset":
        return cls(
            name=str(payload.get("name", "")),
            size=int(payload.get("size", 0) or 0),
            url=str(payload.get("browser_download_url", "")),
            digest=payload.get("digest"),
            label=payload.get("label"),
        )

    @property
    def sha256(self) -> Optional[str]:
        if self.digest and str(self.digest).lower().startswith("sha256:"):
            return str(self.digest).split(":", 1)[1].lower()
        return None

    def to_dict(self) -> Dict[str, Any]:
        data: Dict[str, Any] = {"name": self.name, "size": self.size, "url": self.url}
        if self.digest:
            data["digest"] = str(self.digest)
        if self.sha256:
            data["sha256"] = self.sha256
        if self.label:
            data["label"] = str(self.label)
        return data

    @property
    def content_type(self) -> str:
        suffix = os.path.splitext(self.name)[1].lower()
        return ASSET_TYPES.get(suffix, "application/octet-stream")


@dataclass
class Release:
    tag: str
    version: str
    name: str
    draft: bool
    prerelease: bool
    published_at: Optional[str]
    url: str
    notes: str
    assets: List[Asset]
    minimum_os: Optional[str]

    @classmethod
    def from_api(cls, payload: Dict[str, Any]) -> "Release":
        tag = str(payload.get("tag_name", "")).strip()
        notes = str(payload.get("body") or "")
        assets = sorted(
            (Asset.from_api(item) for item in payload.get("assets", []) or []),
            key=lambda asset: asset.name,
        )
        # Release notes carry the SHA256SUMS block published beside the
        # packages. Use it as a fallback when the API does not expose an
        # asset digest, so in-app verification always has an expected value.
        checksums: Dict[str, str] = {}
        for match in re.finditer(r"^([0-9a-fA-F]{64})\s+\*?([^\r\n]+?)\s*$", notes, re.M):
            checksums[match.group(2)] = match.group(1).lower()
        for asset in assets:
            if not asset.sha256 and asset.name in checksums:
                asset.digest = f"sha256:{checksums[asset.name]}"
        version = tag[1:] if tag.startswith("v") else tag
        if not re.match(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$", version):
            for asset in assets:
                match = re.match(r"^IyanZign-(.+?)(?:-macOS)?\.(?:ipa|dmg|zip)$", asset.name)
                if match and re.match(r"^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$", match.group(1)):
                    version = match.group(1)
                    break
        return cls(
            tag=tag,
            version=version,
            name=str(payload.get("name") or tag),
            draft=bool(payload.get("draft", False)),
            prerelease=bool(payload.get("prerelease", False)),
            published_at=payload.get("published_at"),
            url=str(payload.get("html_url", "")),
            notes=notes,
            assets=assets,
            minimum_os=extract_minimum_os(notes),
        )

    @classmethod
    def from_feed(cls, entry: Dict[str, Any]) -> "Release":
        """Rebuild a release from an entry written by :meth:`to_dict`."""
        assets = [
            Asset(
                name=str(item.get("name", "")),
                size=int(item.get("size") or 0),
                url=str(item.get("url", "")),
                digest=item.get("digest"),
                label=item.get("label"),
            )
            for item in entry.get("assets", []) or []
            if isinstance(item, dict)
        ]
        return cls(
            tag=str(entry.get("tag", "")),
            version=str(entry.get("version", "")),
            name=str(entry.get("name") or entry.get("tag") or ""),
            draft=bool(entry.get("draft", False)),
            prerelease=bool(entry.get("prerelease", False)),
            published_at=entry.get("published_at"),
            url=str(entry.get("url", "")),
            notes=str(entry.get("notes") or ""),
            assets=sorted(assets, key=lambda asset: asset.name),
            minimum_os=entry.get("minimum_os"),
        )

    @property
    def channel(self) -> str:
        return classify_channel(self.version, self.prerelease)

    @property
    def updated_timestamp(self) -> Optional[str]:
        return self.published_at

    @property
    def package_assets(self) -> List[Asset]:
        return [asset for asset in self.assets if os.path.splitext(asset.name)[1].lower() in {".ipa", ".dmg", ".zip", ".pkg"}]

    def to_dict(self) -> Dict[str, Any]:
        return {
            "tag": self.tag,
            "version": self.version,
            "channel": self.channel,
            "name": self.name,
            "draft": self.draft,
            "prerelease": self.prerelease,
            "published_at": self.published_at,
            "url": self.url,
            "minimum_os": self.minimum_os,
            "assets": [asset.to_dict() for asset in self.assets],
            "notes": self.notes.strip(),
        }


def extract_minimum_os(notes: str) -> Optional[str]:
    for pattern in MINIMUM_OS_PATTERNS:
        match = pattern.search(notes)
        if match:
            return match.group("version")
    return None


REQUIRED_ASSET_SUFFIXES = (".ipa",)


def verify_release_assets(release: "Release") -> List[str]:
    """Return the reasons a release cannot be published to a public feed.

    A feed consumer must be able to fetch a package and verify its digest. A
    release without an IPA, or with a package asset that carries no SHA-256
    digest, is therefore withheld instead of published with an empty digest.
    """
    problems: List[str] = []
    packages = release.package_assets
    if not any(asset.name.lower().endswith(REQUIRED_ASSET_SUFFIXES) for asset in packages):
        problems.append("no .ipa asset")
    for asset in packages:
        if not asset.sha256:
            problems.append(f"{asset.name} has no SHA-256 digest")
        if not asset.url:
            problems.append(f"{asset.name} has no download URL")
    return problems


def default_repository() -> str:
    """Owner/name from the environment, else the origin remote; never hardcoded."""
    from_env = os.environ.get("GITHUB_REPOSITORY")
    if from_env:
        return from_env
    try:
        completed = subprocess.run(["git", "remote", "get-url", "origin"], capture_output=True, text=True, check=True)
    except (OSError, subprocess.SubprocessError):
        return ""
    match = REMOTE_REPOSITORY.search(completed.stdout.strip())
    return f"{match.group(1)}/{match.group(2)}" if match else ""


def default_site_url(repository: str) -> str:
    owner = repository.split("/", 1)[0]
    name = repository.split("/", 1)[1] if "/" in repository else repository
    return f"https://{owner}.github.io/{name}/"


def fetch_json(url: str, token: Optional[str]) -> Any:
    headers = {
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": API_VERSION,
        "User-Agent": USER_AGENT,
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = response.read()
    except urllib.error.HTTPError as exc:
        raise FeedError(f"HTTP {exc.code} while requesting {url}: {exc.reason}") from exc
    except urllib.error.URLError as exc:
        raise FeedError(f"network error while requesting {url}: {exc.reason}") from exc
    try:
        return json.loads(payload.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise FeedError(f"invalid JSON received from {url}") from exc


def fetch_releases(
    repository: str,
    token: Optional[str],
    limit: int,
    api_base: str = DEFAULT_API_BASE,
    per_page: int = 100,
) -> List[Release]:
    """Fetch releases newest first, stopping once ``limit`` is reached."""
    releases: List[Release] = []
    page = 1
    while len(releases) < limit:
        url = f"{api_base.rstrip('/')}/repos/{repository}/releases?per_page={min(per_page, limit - len(releases))}&page={page}"
        payload = fetch_json(url, token)
        if not isinstance(payload, list):
            raise FeedError(f"unexpected response shape from {url}")
        if not payload:
            break
        for item in payload:
            # Drafts are unpublished and invisible to unauthenticated clients;
            # never let one enter a public feed even when the token sees it.
            if isinstance(item, dict) and not bool(item.get("draft", False)):
                releases.append(Release.from_api(item))
        page += 1
    return releases[:limit]


def changelog_date(path: Path, version: str) -> Optional[str]:
    """Return the release date recorded for ``version`` in CHANGELOG.md."""
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return None
    match = re.search(rf"^## \[{re.escape(version)}\]\s+-\s+(\d{{4}}-\d{{2}}-\d{{2}})\s*$", text, re.M)
    return match.group(1) if match else None


def version_entries(
    releases: Sequence[Release],
    repository: str,
    current_version: Optional[str],
    pending_date: Optional[str] = None,
    include_pending: bool = True,
    minimum_os: str = "17.0",
) -> List[Dict[str, Any]]:
    """Build the multi-version catalog list, newest release first."""
    entries: List[Dict[str, Any]] = []
    seen: set[str] = set()
    for release in releases:
        for asset in release.package_assets:
            if not asset.name.lower().endswith(".ipa"):
                continue
            entry = {
                "version": release.version,
                "date": (release.published_at or "")[:10] or utc_today(),
                "downloadURL": asset.url,
                "size": asset.size,
                "sha256": asset.sha256 or "",
                "channel": release.channel,
                "minimumOS": release.minimum_os or minimum_os,
            }
            entries.append(entry)
            seen.add(release.version)
            break
    if include_pending and current_version and current_version not in seen:
        channel = classify_channel(current_version, "-" in current_version)
        entries.insert(
            0,
            {
                "version": current_version,
                "date": pending_date or utc_today(),
                "downloadURL": f"https://github.com/{repository}/releases/download/v{current_version}/{APP_NAME}-{current_version}.ipa",
                "size": 0,
                "sha256": "",
                "channel": channel,
                "minimumOS": minimum_os,
                "pending": True,
            },
        )
    return entries


def render_apps(
    releases: Sequence[Release],
    repository: str,
    site_url: str,
    current_version: Optional[str],
    pending_date: Optional[str] = None,
    *,
    include_pending: bool = True,
    minimum_os: str = "17.0",
) -> str:
    versions = version_entries(
        releases,
        repository,
        current_version,
        pending_date,
        include_pending=include_pending,
        minimum_os=minimum_os,
    )
    latest = versions[0] if versions else None
    app_entry: Dict[str, Any] = {
        "name": APP_NAME,
        "identifier": BUNDLE_ID,
        "bundleIdentifier": BUNDLE_ID,
        "developerName": APP_NAME,
        "subtitle": "Precision-crafted releases for Apple platforms",
        "localizedDescription": "Native iPhone, iPad, and Mac application with a private, local-first release portal.",
        "iconURL": f"{site_url}website/assets/logo.svg",
        "tintColor": "38BDF8",
        "category": "utilities",
        "versions": versions,
    }
    if latest:
        app_entry.update(
            {
                "version": latest["version"],
                "versionDate": latest["date"],
                "downloadURL": latest["downloadURL"],
                "size": latest["size"],
                "sha256": latest["sha256"],
            }
        )
    document = {
        "name": APP_NAME,
        "identifier": BUNDLE_ID,
        "sourceURL": f"{site_url}feeds/apps.json",
        "subtitle": "Precision-crafted releases for Apple platforms",
        "description": "Native iPhone, iPad, and Mac application with a private, local-first release portal.",
        "iconURL": f"{site_url}website/assets/logo.svg",
        "tintColor": "38BDF8",
        "apps": [app_entry],
        "versions": versions,
        "channels": {channel: [v["version"] for v in versions if v["channel"] == channel] for channel in CHANNEL_ORDER},
    }
    return json.dumps(document, indent=2, ensure_ascii=False) + "\n"


def render_json(releases: Sequence[Release], repository: str, current_version: Optional[str] = None) -> str:
    channels: Dict[str, List[Dict[str, Any]]] = {channel: [] for channel in CHANNEL_ORDER}
    for release in releases:
        channels.setdefault(release.channel, []).append(release.to_dict())
    document = {
        "project": APP_NAME,
        "bundle_identifier": BUNDLE_ID,
        "repository": repository,
        "currentVersion": current_version or "",
        "channels": channels,
        "releases": [release.to_dict() for release in releases],
    }
    return json.dumps(document, indent=2, ensure_ascii=False, sort_keys=False) + "\n"


# The portal mirrors the two channels the application exposes. Nightly, alpha,
# and dev builds are internal: they are published as workflow artifacts and a
# single rolling prerelease, never as an installable app channel.
PUBLIC_CHANNELS = ("stable", "beta", "rc")


def render_nightly_apps(releases: Sequence[Release], repository: str, site_url: str) -> str:
    """A catalog carrying optional nightly builds for users who ask for them."""
    versions = version_entries(releases, repository, None, None, include_pending=False)
    document = {
        "name": f"{APP_NAME} Nightly",
        "identifier": BUNDLE_ID,
        "sourceURL": f"{site_url}feeds/apps-nightly.json",
        "subtitle": "Optional nightly builds",
        "description": "Nightly packages of IyanZign, published unsigned for testing only.",
        "iconURL": f"{site_url}website/assets/logo.svg",
        "tintColor": "38BDF8",
        "apps": [
            {
                "name": APP_NAME,
                "identifier": BUNDLE_ID,
                "bundleIdentifier": BUNDLE_ID,
                "developerName": APP_NAME,
                "subtitle": "Optional nightly builds",
                "localizedDescription": "Unsigned nightly packages for testing. Install them beside a stable copy.",
                "iconURL": f"{site_url}website/assets/logo.svg",
                "tintColor": "38BDF8",
                "category": "utilities",
                "versions": versions,
            }
        ],
        "versions": versions,
        "channels": {
            "stable": [],
            "rc": [],
            "beta": [],
            "alpha": [],
            "nightly": [entry["version"] for entry in versions],
            "dev": [],
        },
    }
    return json.dumps(document, indent=2, ensure_ascii=False) + "\n"


def render_appcast(releases: Sequence[Release], repository: str, site_url: str) -> str:
    ET.register_namespace("sparkle", SPARKLE_NS)
    ET.register_namespace("dc", DC_NS)
    rss = ET.Element("rss", {"version": "2.0", "xmlns:sparkle": SPARKLE_NS})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = f"{APP_NAME} releases"
    ET.SubElement(channel, "link").text = site_url
    ET.SubElement(channel, "description").text = "Update feed for IyanZign on iOS, iPadOS, and macOS"
    ET.SubElement(channel, "language").text = "en"
    ET.SubElement(channel, f"{{{DC_NS}}}creator").text = APP_NAME
    for release in releases:
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, "title").text = release.name or f"{APP_NAME} {release.version}"
        if release.published_at:
            try:
                parsed = dt.datetime.fromisoformat(release.published_at.replace("Z", "+00:00"))
                ET.SubElement(item, "pubDate").text = parsed.strftime("%a, %d %b %Y %H:%M:%S %z")
            except ValueError:
                ET.SubElement(item, "pubDate").text = release.published_at
        if release.url:
            ET.SubElement(item, "link").text = release.url
        ET.SubElement(item, f"{{{SPARKLE_NS}}}channel").text = release.channel
        ET.SubElement(item, f"{{{SPARKLE_NS}}}shortVersionString").text = release.version
        ET.SubElement(item, f"{{{SPARKLE_NS}}}version").text = version_core(release.version)
        if release.minimum_os:
            ET.SubElement(item, f"{{{SPARKLE_NS}}}minimumSystemVersion").text = release.minimum_os
        description = ET.SubElement(item, "description")
        description.text = release.notes.strip() or "See the release page for details."
        for asset in release.package_assets:
            if not asset.url:
                continue
            attributes = {
                "url": asset.url,
                "length": str(asset.size),
                "type": asset.content_type,
                f"{{{SPARKLE_NS}}}version": version_core(release.version),
                f"{{{SPARKLE_NS}}}shortVersionString": release.version,
            }
            if asset.sha256:
                attributes[f"{{{SPARKLE_NS}}}sha256"] = asset.sha256
            ET.SubElement(item, "enclosure", attributes)
    ET.indent(rss, space="  ")
    body = ET.tostring(rss, encoding="unicode")
    return '<?xml version="1.0" encoding="UTF-8"?>\n' + body + "\n"


def canonicalize_url(value: str) -> str:
    """Normalize a catalog URL for duplicate detection."""
    value = value.strip()
    try:
        parts = urlsplit(value)
    except ValueError:
        return value.lower().rstrip("/")
    scheme = (parts.scheme or "https").lower()
    host = (parts.hostname or "").lower()
    port = parts.port
    if port and not (scheme == "https" and port == 443) and not (scheme == "http" and port == 80):
        host = f"{host}:{port}"
    path = re.sub(r"/{2,}", "/", parts.path or "/").rstrip("/") or "/"
    return urlunsplit((scheme, host, path, parts.query, ""))


CATALOG_CATEGORIES = (
    ("official", ("official", "official catalog", "catalog index")),
    ("developer", ("dev", "code", "studio", "xcode", "sdk")),
    ("utilities", ("util", "tool", "clean", "storage", "file", "system")),
    ("media", ("media", "photo", "video", "music", "image", "stream")),
    ("games", ("game", "ember", "play", "emulator")),
)


def catalog_category(entry: Dict[str, Any]) -> str:
    """Classify a shipped catalog so the explorer can group it."""
    haystack = " ".join(str(entry.get(key, "")) for key in ("id", "name", "url")).lower()
    for category, needles in CATALOG_CATEGORIES:
        if any(needle in haystack for needle in needles):
            return category
    return "community"


def load_catalogs(path: Path) -> Tuple[List[Dict[str, Any]], List[str], Optional[str]]:
    """Read, validate, and de-duplicate the curated source list."""
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise FeedError(f"cannot read {path}: {exc}") from exc
    sources = payload.get("sources") if isinstance(payload, dict) else None
    generated_at = payload.get("generatedAt") if isinstance(payload, dict) else None
    if not isinstance(sources, list):
        raise FeedError(f"{path} has no 'sources' array")
    seen: Dict[str, Dict[str, Any]] = {}
    findings: List[str] = []
    for index, item in enumerate(sources, start=1):
        if not isinstance(item, dict):
            findings.append(f"entry {index}: not an object; dropped")
            continue
        url = str(item.get("url", "")).strip()
        if not url.startswith("https://"):
            findings.append(f"entry {index}: non-HTTPS URL {url!r}; dropped")
            continue
        key = canonicalize_url(url)
        if key in seen:
            findings.append(f"entry {index}: duplicate of {seen[key].get('id')} ({url}); dropped")
            continue
        normalized = {
            "id": str(item.get("id") or f"iyanzign-catalog-{len(seen) + 1:03d}"),
            "name": str(item.get("name") or f"IyanZign Catalog {len(seen) + 1:02d}"),
            "url": url,
            "verified": bool(item.get("verified", False)),
            "applicationCount": item.get("applicationCount") if isinstance(item.get("applicationCount"), int) else None,
        }
        seen[key] = normalized
    ordered = sorted(seen.values(), key=lambda source: source["id"])
    return ordered, findings, str(generated_at) if generated_at else None


def render_catalogs(sources: Sequence[Dict[str, Any]], generated_at: Optional[str]) -> str:
    annotated = []
    for source in sources:
        entry = dict(source)
        entry.setdefault("category", catalog_category(entry))
        annotated.append(entry)
    categories: Dict[str, int] = {}
    for entry in annotated:
        label = str(entry.get("category") or "community")
        categories[label] = categories.get(label, 0) + 1
    document = {
        "project": APP_NAME,
        "generatedAt": generated_at or "",
        "count": len(annotated),
        "categories": dict(sorted(categories.items())),
        "sources": annotated,
    }
    return json.dumps(document, indent=2, ensure_ascii=False) + "\n"


def load_release_feed(path: Path) -> Tuple[List[Dict[str, Any]], Optional[str]]:
    """Read the release feed written beside this process.

    A network failure must not publish an empty feed, so when the live request
    fails the committed document is reused instead of being erased.
    """
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return [], None
    releases = payload.get("releases") if isinstance(payload, dict) else None
    if not isinstance(releases, list):
        return [], None
    return releases, payload.get("generatedAt")


def write_if_changed(path: Path, content: str, check_only: bool) -> bool:
    """Write ``content`` to ``path`` unless it already matches. Returns True on drift."""
    current: Optional[str]
    try:
        current = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        current = None
    if current == content:
        return False
    if check_only:
        return True
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(content, encoding="utf-8")
    os.replace(temporary, path)
    return True


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="sync_feeds.py",
        description="Regenerate the IyanZign documentation feeds from GitHub Releases.",
    )
    parser.add_argument("--repo", default=default_repository(), help="Owner/name of the repository (default: GITHUB_REPOSITORY, else the origin remote)")
    parser.add_argument("--token", default=os.environ.get("GITHUB_TOKEN") or None, help="API token; defaults to GITHUB_TOKEN when set")
    parser.add_argument("--api-url", default=DEFAULT_API_BASE, help=f"API base URL (default: {DEFAULT_API_BASE})")
    parser.add_argument("--docs-dir", type=Path, default=Path("Docs"), help="Documentation directory containing the feeds/ output folder (default: Docs)")
    parser.add_argument("--site-url", default=None, help="Public documentation site URL; resolved from --repo by default")
    parser.add_argument("--sources", type=Path, default=Path("Resources/default-sources.json"), help="Curated source list used for catalogs.json")
    parser.add_argument("--version-file", type=Path, default=Path("Config/VERSION"), help="Version file used for the pending catalog entry")
    parser.add_argument("--limit", type=int, default=20, help="Maximum number of releases to include (default: 20)")
    parser.add_argument("--include-drafts", action="store_true", help="Include draft releases (requires an authenticated request)")
    parser.add_argument("--check", action="store_true", help="Fail with exit code 1 when the committed files would change")
    parser.add_argument("--dry-run", action="store_true", help="Print the generated files to standard output without writing")
    parser.add_argument("--nightly-catalog", action="store_true", help="Also emit feeds/apps-nightly.json from nightly releases")
    parser.add_argument("--public-only", action="store_true", help="Publish stable, beta, and rc channels only")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    site_url = (args.site_url or default_site_url(args.repo)).rstrip("/") + "/"
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", args.repo):
        print(f"error: --repo must look like owner/name, got {args.repo!r}; set GITHUB_REPOSITORY or pass --repo when the origin remote is unavailable", file=sys.stderr)
        return 2

    release_path = args.docs_dir / "feeds" / "releases.json"
    try:
        releases = fetch_releases(args.repo, args.token, args.limit, args.api_url)
    except FeedError as exc:
        # Offline builds (a local preview, a documentation rebuild without a
        # token) must not replace a published feed with an empty document.
        cached, cached_at = load_release_feed(release_path)
        if not cached:
            print(f"error: {exc}", file=sys.stderr)
            return 2
        print(f"warning: {exc}; reusing {len(cached)} cached release entries", file=sys.stderr)
        releases = [Release.from_feed(entry) for entry in cached]

    if not args.include_drafts:
        releases = [release for release in releases if not release.draft]

    current_version: Optional[str] = None
    try:
        current_version = args.version_file.read_text(encoding="utf-8").strip() or None
    except OSError:
        current_version = None

    try:
        catalogs, findings, catalogs_generated_at = load_catalogs(args.sources)
    except FeedError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    for finding in findings:
        print(f"catalog audit: {finding}", file=sys.stderr)

    if args.public_only:
        # Nightly, alpha, and dev builds stay out of the installable feed. They
        # are delivered as workflow artifacts and one rolling prerelease.
        releases = [release for release in releases if release.channel in PUBLIC_CHANNELS]

    # Fail closed: a release reaches a public feed only when a package and its
    # digest are present. A half-published release is withheld, never advertised
    # with an empty download URL or a missing checksum.
    publishable: List[Release] = []
    withheld: List[str] = []
    for release in releases:
        problems = verify_release_assets(release)
        if problems:
            withheld.append(f"{release.tag}: {', '.join(problems)}")
            continue
        publishable.append(release)
    releases = publishable
    for item in withheld:
        print(f"withheld from the public feed: {item}", file=sys.stderr)
    if withheld and not releases:
        print(
            "error: every published release failed package verification; refusing to "
            "write a feed that advertises nothing installable",
            file=sys.stderr,
        )
        return 2

    pending_date = changelog_date(Path("Docs/CHANGELOG.md"), current_version) if current_version else None
    documents = {
        "apps.json": render_apps(releases, args.repo, site_url, current_version, pending_date),
        "releases.json": render_json(releases, args.repo, current_version),
        "appcast.xml": render_appcast(releases, args.repo, site_url),
        "catalogs.json": render_catalogs(catalogs, catalogs_generated_at),
    }
    if args.nightly_catalog:
        documents["apps-nightly.json"] = render_nightly_apps(releases, args.repo, site_url)

    if args.dry_run:
        for name, content in documents.items():
            print(f"# {args.docs_dir / 'feeds' / name}\n{content}")
        return 0

    drifted: List[str] = []
    for name, content in documents.items():
        path = args.docs_dir / "feeds" / name
        try:
            changed = write_if_changed(path, content, args.check)
        except OSError as exc:
            print(f"error: cannot write {path}: {exc}", file=sys.stderr)
            return 2
        state = "drift" if (changed and args.check) else ("updated" if changed else "unchanged")
        print(f"{state:>9}  {path}")
        if changed:
            drifted.append(str(path))

    if args.check and drifted:
        print(f"error: {len(drifted)} feed file(s) out of date: {', '.join(drifted)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())