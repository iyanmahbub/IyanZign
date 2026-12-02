#!/usr/bin/env python3
"""Synchronize published release metadata into the documentation site.

The script reads the GitHub Releases API for the IyanZign repository
(authenticated with ``GITHUB_TOKEN`` when present, unauthenticated otherwise)
and regenerates two files inside the documentation directory:

``releases.json``
    Machine-readable feed: tag, version, publication date, prerelease and
    draft flags, release notes, page URL, minimum OS version, and every
    downloadable asset with its size, digest, and URL.

``appcast.xml``
    An Atom feed with one entry per release and one enclosure per package
    asset, suitable for in-app update checks.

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
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence
from xml.sax.saxutils import escape

APP_NAME = "IyanZign"
BUNDLE_ID = "com.iyanzign.app"
REMOTE_REPOSITORY = re.compile(r"github\.com[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$")
DEFAULT_API_BASE = "https://api.github.com"
API_VERSION = "2022-11-28"
USER_AGENT = f"{APP_NAME}-feed-synchronizer"

ATOM_NS = "http://www.w3.org/2005/Atom"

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


class FeedError(RuntimeError):
    """Raised when release data cannot be retrieved or processed."""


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

    def to_dict(self) -> Dict[str, Any]:
        data: Dict[str, Any] = {"name": self.name, "size": self.size, "url": self.url}
        if self.digest:
            data["digest"] = str(self.digest)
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
        return cls(
            tag=tag,
            version=tag[1:] if tag.startswith("v") else tag,
            name=str(payload.get("name") or tag),
            draft=bool(payload.get("draft", False)),
            prerelease=bool(payload.get("prerelease", False)),
            published_at=payload.get("published_at"),
            url=str(payload.get("html_url", "")),
            notes=notes,
            assets=sorted(
                (Asset.from_api(item) for item in payload.get("assets", []) or []),
                key=lambda asset: asset.name,
            ),
            minimum_os=extract_minimum_os(notes),
        )

    @property
    def updated_timestamp(self) -> Optional[str]:
        """ISO-8601 timestamp used for Atom ``updated`` elements."""
        return self.published_at

    def to_dict(self) -> Dict[str, Any]:
        return {
            "tag": self.tag,
            "version": self.version,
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
    """Find the minimum OS version declared in the release notes."""
    for pattern in MINIMUM_OS_PATTERNS:
        match = pattern.search(notes)
        if match:
            return match.group("version")
    return None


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
            if isinstance(item, dict):
                releases.append(Release.from_api(item))
        page += 1
    return releases[:limit]


def render_json(releases: Sequence[Release], repository: str) -> str:
    document = {
        "project": APP_NAME,
        "bundle_identifier": BUNDLE_ID,
        "repository": repository,
        "releases": [release.to_dict() for release in releases],
    }
    return json.dumps(document, indent=2, ensure_ascii=False, sort_keys=False) + "\n"


def render_appcast(releases: Sequence[Release], repository: str, site_url: str) -> str:
    ET.register_namespace("", ATOM_NS)
    feed = ET.Element(f"{{{ATOM_NS}}}feed")
    ET.SubElement(feed, f"{{{ATOM_NS}}}id").text = f"{site_url.rstrip('/')}/appcast.xml"
    ET.SubElement(feed, f"{{{ATOM_NS}}}title").text = f"{APP_NAME} releases"
    subtitle = ET.SubElement(feed, f"{{{ATOM_NS}}}subtitle")
    subtitle.text = "Update feed for IyanZign on iOS, iPadOS, and macOS"
    ET.SubElement(feed, f"{{{ATOM_NS}}}generator").text = f"{APP_NAME} feed synchronizer"
    updated = max((r.published_at or "" for r in releases), default=None)
    if updated:
        ET.SubElement(feed, f"{{{ATOM_NS}}}updated").text = updated
    for rel, href in (("self", f"{site_url.rstrip('/')}/appcast.xml"), ("alternate", f"https://github.com/{repository}/releases")):
        ET.SubElement(feed, f"{{{ATOM_NS}}}link", {"rel": rel, "href": href})
    ET.SubElement(feed, f"{{{ATOM_NS}}}link", {"rel": "releases", "href": f"{site_url.rstrip('/')}/releases.json", "type": "application/json"})

    for release in releases:
        entry = ET.SubElement(feed, f"{{{ATOM_NS}}}entry")
        ET.SubElement(entry, f"{{{ATOM_NS}}}id").text = release.url or release.tag
        ET.SubElement(entry, f"{{{ATOM_NS}}}title").text = release.name or f"{APP_NAME} {release.version}"
        timestamp = release.updated_timestamp
        if timestamp:
            ET.SubElement(entry, f"{{{ATOM_NS}}}updated").text = timestamp
        if release.url:
            ET.SubElement(entry, f"{{{ATOM_NS}}}link", {"rel": "alternate", "type": "text/html", "href": release.url})
        if release.prerelease:
            ET.SubElement(entry, f"{{{ATOM_NS}}}category", {"term": "prerelease", "label": "Pre-release"})
        for asset in release.assets:
            if not asset.url:
                continue
            ET.SubElement(
                entry,
                f"{{{ATOM_NS}}}link",
                {
                    "rel": "enclosure",
                    "href": asset.url,
                    "length": str(asset.size),
                    "type": asset.content_type,
                    "title": asset.label or asset.name,
                },
            )
        content = ET.SubElement(entry, f"{{{ATOM_NS}}}content", {"type": "html"})
        content.text = escape(release.notes.strip() or "See the release page for details.")

    ET.indent(feed, space="  ")
    body = ET.tostring(feed, encoding="unicode")
    return '<?xml version="1.0" encoding="UTF-8"?>\n' + body + "\n"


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
        description="Regenerate the IyanZign documentation release feed from GitHub Releases.",
    )
    parser.add_argument("--repo", default=default_repository(), help="Owner/name of the repository (default: GITHUB_REPOSITORY, else the origin remote)")
    parser.add_argument("--token", default=os.environ.get("GITHUB_TOKEN") or None, help="API token; defaults to GITHUB_TOKEN when set")
    parser.add_argument("--api-url", default=DEFAULT_API_BASE, help=f"API base URL (default: {DEFAULT_API_BASE})")
    parser.add_argument("--docs-dir", type=Path, default=Path("Docs"), help="Directory receiving releases.json and appcast.xml (default: Docs)")
    parser.add_argument("--site-url", default=None, help="Public documentation site URL; derived from --repo by default")
    parser.add_argument("--limit", type=int, default=20, help="Maximum number of releases to include (default: 20)")
    parser.add_argument("--include-drafts", action="store_true", help="Include draft releases (requires an authenticated request)")
    parser.add_argument("--check", action="store_true", help="Fail with exit code 1 when the committed files would change")
    parser.add_argument("--dry-run", action="store_true", help="Print the generated files to standard output without writing")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    site_url = (args.site_url or default_site_url(args.repo)).rstrip("/") + "/"
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", args.repo):
        print(f"error: --repo must look like owner/name, got {args.repo!r}; set GITHUB_REPOSITORY or pass --repo when the origin remote is unavailable", file=sys.stderr)
        return 2

    try:
        releases = fetch_releases(args.repo, args.token, args.limit, args.api_url)
    except FeedError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    if not args.include_drafts:
        releases = [release for release in releases if not release.draft]

    json_document = render_json(releases, args.repo)
    appcast_document = render_appcast(releases, args.repo, site_url)

    if args.dry_run:
        print(f"# {args.docs_dir / 'releases.json'}\n{json_document}")
        print(f"# {args.docs_dir / 'appcast.xml'}\n{appcast_document}")
        return 0

    targets = (
        (args.docs_dir / "releases.json", json_document),
        (args.docs_dir / "appcast.xml", appcast_document),
    )
    drifted: List[str] = []
    for path, content in targets:
        try:
            changed = write_if_changed(path, content, args.check)
        except OSError as exc:
            print(f"error: cannot write {path}: {exc}", file=sys.stderr)
            return 2
        state = "drift" if (changed and args.check) else ("updated" if changed else "unchanged")
        print(f"{state:>9}  {path}  ({len(releases)} release{'s' if len(releases) != 1 else ''})")
        if changed:
            drifted.append(str(path))

    if args.check and drifted:
        print(f"error: {len(drifted)} feed file(s) out of date: {', '.join(drifted)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
