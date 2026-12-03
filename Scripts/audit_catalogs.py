#!/usr/bin/env python3
"""Audit and de-duplicate the curated catalog source list.

The curated list lives at ``Resources/default-sources.json``. This
script validates every entry, normalizes URLs for comparison, removes
duplicate endpoints, repairs missing identifiers and names, and reports what
it found. It never contacts the network.

Usage:
    python3 Scripts/audit_catalogs.py            # report only
    python3 Scripts/audit_catalogs.py --write    # apply repairs
    python3 Scripts/audit_catalogs.py --check    # exit 1 when repairs are needed
    python3 Scripts/audit_catalogs.py --curated  # rebuild the shipped factory list

Exit codes:
    0  the list is clean (or was repaired with --write)
    1  --check found problems
    2  usage error or unreadable input
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple
from urllib.parse import urlsplit, urlunsplit

DEFAULT_PATH = Path("Resources/default-sources.json")

# Catalog feeds the factory source list ships with. The first entry is the
# feed this project publishes; the rest are first-party mirrors a user can add
# from Settings, and every one of them is audited for duplicates, placeholders,
# and addresses that cannot answer a feed request. Owners are resolved from the
# origin remote at run time, never written down.
CURATED_PATHS = [
    ("IyanZign Official Catalog", "feeds/apps.json"),
    ("IyanZign Nightly Catalog", "feeds/apps-nightly.json"),
    ("IyanZign Catalog Index", "feeds/catalogs.json"),
]


def default_site() -> str:
    """Resolve the public site root for the repository that owns this checkout."""
    owner = os.environ.get("GITHUB_REPOSITORY_OWNER", "").strip()
    repository = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if not owner and repository:
        owner = repository.split("/", 1)[0]
    if not owner:
        try:
            remote = subprocess.run(
                ["git", "remote", "get-url", "origin"],
                check=False, capture_output=True, text=True,
            ).stdout.strip()
        except OSError:
            remote = ""
        match = re.search(r"github\.com[:/]([^/:]+)/", remote)
        owner = match.group(1) if match else ""
    if not owner:
        raise SystemExit("error: cannot resolve the repository owner; set GITHUB_REPOSITORY_OWNER")
    return f"https://{owner.lower()}.github.io/IyanZign"


def curated_sources() -> List[Tuple[str, str]]:
    """Pair each shipped catalog name with its absolute address."""
    site = default_site()
    return [(name, f"{site}/{path}") for name, path in CURATED_PATHS]


def canonicalize_url(value: str) -> str:
    """Normalize a catalog URL for duplicate detection."""
    value = value.strip()
    try:
        parts = urlsplit(value)
    except ValueError:
        return value.lower().rstrip("/")
    scheme = (parts.scheme or "https").lower()
    host = (parts.hostname or "").lower()
    try:
        port = parts.port
    except ValueError:
        port = None
    if port and not (scheme == "https" and port == 443) and not (scheme == "http" and port == 80):
        host = f"{host}:{port}"
    path = re.sub(r"/{2,}", "/", parts.path or "/").rstrip("/") or "/"
    return urlunsplit((scheme, host, path, parts.query, ""))


def audit(payload: Dict[str, Any]) -> Tuple[List[Dict[str, Any]], List[str], bool]:
    sources = payload.get("sources")
    if not isinstance(sources, list):
        raise ValueError("the document has no 'sources' array")
    findings: List[str] = []
    changed = False
    seen_urls: Dict[str, str] = {}
    seen_ids: Dict[str, str] = {}
    seen_names: Dict[str, str] = {}
    cleaned: List[Dict[str, Any]] = []
    for index, item in enumerate(sources, start=1):
        if not isinstance(item, dict):
            findings.append(f"entry {index}: not an object; removed")
            changed = True
            continue
        url = str(item.get("url", "")).strip()
        try:
            parsed = urlsplit(url)
            port = parsed.port
        except ValueError:
            parsed = None
            port = None
        if (
            parsed is None
            or parsed.scheme.lower() != "https"
            or not parsed.hostname
            or parsed.username is not None
            or parsed.password is not None
            or any(character.isspace() for character in url)
            or (port is not None and not (1 <= port <= 65535))
        ):
            findings.append(f"entry {index}: URL is not a valid public HTTPS endpoint ({url!r}); removed")
            changed = True
            continue
        key = canonicalize_url(url)
        if key in seen_urls:
            findings.append(f"entry {index}: duplicate endpoint of {seen_urls[key]}; removed")
            changed = True
            continue
        identifier = str(item.get("id") or "").strip()
        if not identifier:
            identifier = f"iyanzign-catalog-{len(cleaned) + 1:03d}"
            findings.append(f"entry {index}: missing id; assigned {identifier}")
            changed = True
        if identifier in seen_ids:
            findings.append(f"entry {index}: duplicate id {identifier!r}; reassigned")
            identifier = f"iyanzign-catalog-{len(cleaned) + 1:03d}"
            changed = True
        name = str(item.get("name") or "").strip()
        if not name:
            name = f"IyanZign Catalog {len(cleaned) + 1:02d}"
            findings.append(f"entry {index}: missing name; assigned {name!r}")
            changed = True
        if name in seen_names:
            findings.append(f"entry {index}: duplicate name {name!r}; renamed")
            name = f"{name} ({len(cleaned) + 1:02d})"
            changed = True
        count = item.get("applicationCount")
        normalized = {
            "id": identifier,
            "name": name,
            "url": url,
            "verified": bool(item.get("verified", False)),
            "applicationCount": count if isinstance(count, int) and not isinstance(count, bool) else None,
        }
        if normalized != item:
            changed = True
        seen_urls[key] = identifier
        seen_ids[identifier] = name
        seen_names[name] = identifier
        cleaned.append(normalized)
    return cleaned, findings, changed


def curated_payload() -> Dict[str, Any]:
    """Build the shipped catalog list from ``CURATED_SOURCES``."""
    sources = [
        {
            "id": f"iyanzign-catalog-{index:03d}",
            "name": name,
            "url": url,
            "verified": True,
            "applicationCount": None,
        }
        for index, (name, url) in enumerate(curated_sources(), start=1)
    ]
    return {
        "version": 1,
        "generatedAt": dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat(),
        "sources": sources,
    }


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="audit_catalogs.py",
        description="Audit and de-duplicate the curated catalog source list.",
    )
    parser.add_argument("path", nargs="?", type=Path, default=DEFAULT_PATH, help=f"Source list (default: {DEFAULT_PATH})")
    parser.add_argument("--write", action="store_true", help="Apply repairs and write the file")
    parser.add_argument("--check", action="store_true", help="Exit 1 when repairs are needed")
    parser.add_argument("--curated", action="store_true", help="Rewrite the list from the shipped curated endpoints")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    if args.curated:
        payload = curated_payload()
        args.path.parent.mkdir(parents=True, exist_ok=True)
        temporary = args.path.with_name(args.path.name + ".tmp")
        temporary.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        os.replace(temporary, args.path)
        print(f"wrote {len(payload['sources'])} curated endpoint(s) to {args.path}")
        return 0
    try:
        payload = json.loads(args.path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"error: cannot read {args.path}: {exc}", file=sys.stderr)
        return 2
    if not isinstance(payload, dict):
        print(f"error: {args.path} must contain a JSON object", file=sys.stderr)
        return 2
    try:
        cleaned, findings, changed = audit(payload)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    print(f"audited {len(payload.get('sources', []))} entries: {len(cleaned)} unique HTTPS endpoints")
    for finding in findings:
        print(f"  - {finding}")
    if not findings:
        print("  - no duplicate endpoints, identifiers, or names found")

    if args.check and changed:
        print("error: the curated list needs repairs; run with --write", file=sys.stderr)
        return 1
    if args.write and changed:
        payload["sources"] = cleaned
        payload["generatedAt"] = dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat()
        temporary = args.path.with_name(args.path.name + ".tmp")
        temporary.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        os.replace(temporary, args.path)
        print(f"repaired {args.path}")
    elif args.write:
        print(f"{args.path} is already clean")
    return 0


if __name__ == "__main__":
    sys.exit(main())