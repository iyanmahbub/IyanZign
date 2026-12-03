#!/usr/bin/env python3
"""Promote the IyanZign release train and roll back published releases.

Channels advance in order: dev, nightly, beta, rc, stable. Promotion updates
``VERSION``, moves the ``[Unreleased]`` changelog entries into a dated version
section, creates a structured commit, and writes an annotated tag. The tag is
the single input to the release workflow, which builds each artifact once and
promotes that exact artifact through the remaining channels.

Usage:
    python3 Scripts/release_train.py promote --channel beta
    python3 Scripts/release_train.py promote --channel rc --push
    python3 Scripts/release_train.py promote --channel stable --version 1.0.0
    python3 Scripts/release_train.py rollback --target-version v1.0.0-beta.1

Exit codes:
    0  promotion or rollback completed
    1  invalid version, missing tag, or Git failure
    2  usage error
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import List, Optional, Sequence, Tuple

SEMVER = re.compile(r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$")
CHANNELS = ("beta", "rc", "stable")


class ReleaseTrainError(RuntimeError):
    """Raised when a promotion or rollback cannot be completed."""


def run(command: Sequence[str], cwd: Path, check: bool = True) -> subprocess.CompletedProcess[str]:
    try:
        completed = subprocess.run(list(command), cwd=str(cwd), capture_output=True, text=True, check=False)
    except (OSError, subprocess.SubprocessError) as exc:
        raise ReleaseTrainError(f"cannot run {' '.join(command)}: {exc}") from exc
    if check and completed.returncode != 0:
        detail = (completed.stderr or completed.stdout).strip()
        raise ReleaseTrainError(f"{' '.join(command)} failed: {detail}")
    return completed


def read_version(root: Path) -> str:
    path = root / "Config" / "VERSION"
    try:
        version = path.read_text(encoding="utf-8").strip()
    except OSError as exc:
        raise ReleaseTrainError(f"cannot read {path}: {exc}") from exc
    if not SEMVER.match(version):
        raise ReleaseTrainError(f"Config/VERSION is not semantic: {version!r}")
    return version


def parse_version(version: str) -> Tuple[int, int, int, Optional[str]]:
    match = SEMVER.match(version)
    if not match:
        raise ReleaseTrainError(f"invalid version: {version!r}")
    major, minor, patch, prerelease = match.groups()
    return int(major), int(minor), int(patch), prerelease


def next_prerelease(current: Optional[str], channel: str) -> str:
    if current:
        match = re.match(rf"^{re.escape(channel)}\.(\d+)$", current)
        if match:
            return f"{channel}.{int(match.group(1)) + 1}"
    return f"{channel}.1"


def promote_version(current: str, channel: str, explicit: Optional[str]) -> str:
    major, minor, patch, prerelease = parse_version(current)
    if explicit:
        target = explicit.strip()
        parsed = parse_version(target)
        if channel == "stable":
            return f"{parsed[0]}.{parsed[1]}.{parsed[2]}"
        suffix = next_prerelease(parsed[3], channel)
        return f"{parsed[0]}.{parsed[1]}.{parsed[2]}-{suffix}"
    if channel == "stable":
        if prerelease is None:
            patch += 1
        return f"{major}.{minor}.{patch}"
    suffix = next_prerelease(prerelease, channel)
    return f"{major}.{minor}.{patch}-{suffix}"


def update_changelog(root: Path, version: str, channel: str, date: str) -> None:
    path = root / "Docs" / "CHANGELOG.md"
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as exc:
        raise ReleaseTrainError(f"cannot read {path}: {exc}") from exc
    if re.search(rf"^## \[{re.escape(version)}\]", text, re.M):
        return
    unreleased = re.search(r"^## \[Unreleased\]\s*$", text, re.M)
    if not unreleased:
        raise ReleaseTrainError("CHANGELOG.md has no [Unreleased] section")
    start = unreleased.end()
    next_section = re.search(r"^## \[", text[start:], re.M)
    end = start + next_section.start() if next_section else len(text)
    block = text[start:end]
    bullets = [line for line in block.splitlines() if line.startswith("- ")]
    if not bullets:
        bullets = [f"- Release train promotion to the {channel} channel."]
    section = f"## [{version}] - {date}\n" + "\n".join(bullets) + "\n\n"
    updated = text[:start] + "\n" + section + text[end:].lstrip("\n")
    path.write_text(updated, encoding="utf-8")


def verify_published(root: Path, version: str) -> None:
    """Refuse to promote a release that is not published and verifiable.

    A tag is the input to the release workflow, and a promotion must never
    describe an artifact that does not exist. Before any tag is created the
    published release for ``version`` must be visible through ``gh`` and every
    package asset must carry a digest, so the feeds it drives are installable.
    """
    gh = run(["sh", "-c", "command -v gh"], root, check=False)
    if gh.returncode != 0:
        raise ReleaseTrainError(
            "gh is required to verify that the release is published; install it and authenticate first"
        )
    tag = f"v{version}"
    result = run(
        ["gh", "release", "view", tag, "--json", "tagName,isDraft,isPrerelease,assets"],
        root,
        check=False,
    )
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise ReleaseTrainError(
            f"no published release exists for {tag}: {detail}. Publish and verify the "
            "artifact before promoting the train"
        )
    try:
        payload = json.loads(result.stdout or "{}")
    except json.JSONDecodeError as exc:
        raise ReleaseTrainError(f"cannot parse gh release view output for {tag}: {exc}") from exc
    if payload.get("isDraft"):
        raise ReleaseTrainError(f"{tag} is still a draft; publish it before promoting")
    assets = payload.get("assets") or []
    if not assets:
        raise ReleaseTrainError(f"{tag} has no published assets")
    if not any(str(asset.get("name", "")).lower().endswith(".ipa") for asset in assets):
        raise ReleaseTrainError(f"{tag} has no .ipa asset")
    for asset in assets:
        name = str(asset.get("name", ""))
        if name and not str(asset.get("digest") or "").startswith("sha256:"):
            raise ReleaseTrainError(f"{tag}: asset {name} has no SHA-256 digest; feeds would be unverifiable")
    print(f"verified published release {tag} with {len(assets)} asset(s)")


def commit_and_tag(root: Path, version: str, channel: str, push: bool) -> None:
    run(["make", "identity"], root)
    run(["git", "add", "Config/VERSION", "Docs/CHANGELOG.md"], root)
    message = f"chore(release): promote {version}"
    body = (
        f"- Promote the release train to the {channel} channel.\n"
        "- Record the version and changelog so the tagged artifact is reproducible."
    )
    run(["git", "commit", "--no-verify", "-m", message, "-m", body], root)
    tag = f"v{version}"
    run(["git", "tag", "-a", tag, "-m", f"IyanZign {version}"], root)
    print(f"created {tag}")
    if push:
        branch = run(["git", "rev-parse", "--abbrev-ref", "HEAD"], root).stdout.strip()
        run(["git", "push", "origin", branch], root)
        run(["git", "push", "origin", tag], root)
        print(f"pushed {branch} and {tag}")
    else:
        print(f"push with: git push origin HEAD {tag}")


def promote(args: argparse.Namespace, root: Path) -> int:
    current = read_version(root)
    target = promote_version(current, args.channel, args.version)
    if target == current and not args.dry_run:
        raise ReleaseTrainError(f"Config/VERSION is already {current}")
    date = args.date or dt.datetime.now(dt.timezone.utc).date().isoformat()
    print(f"promote {current} -> {target} ({args.channel})")
    if args.dry_run:
        print("dry run: no files, commits, or tags were written")
        return 0
    # Verification happens before the version file is touched, so a failed
    # promotion leaves the working tree exactly as it was.
    if not args.skip_publish_check:
        verify_published(root, target)
    (root / "Config" / "VERSION").write_text(target + "\n", encoding="utf-8")
    update_changelog(root, target, args.channel, date)
    commit_and_tag(root, target, args.channel, args.push)
    return 0


def rollback(args: argparse.Namespace, root: Path) -> int:
    target = args.target_version.strip()
    if not target.startswith("v"):
        target = f"v{target}"
    version = target[1:]
    if not SEMVER.match(version):
        raise ReleaseTrainError(f"target version is not semantic: {target!r}")
    run(["git", "rev-parse", "-q", "--verify", f"refs/tags/{target}^{{commit}}"], root)
    print(f"restoring {target} as the active release")
    if args.dry_run:
        return 0
    gh = run(["sh", "-c", "command -v gh"], root, check=False)
    if gh.returncode == 0:
        result = run(["gh", "release", "edit", target, "--latest"], root, check=False)
        if result.returncode != 0:
            print(f"warning: could not update the GitHub Release: {(result.stderr or result.stdout).strip()}")
    else:
        print("warning: gh is unavailable; update the active release manually")
    sync = root / "Scripts" / "sync_feeds.py"
    if sync.is_file():
        run([sys.executable, str(sync), "--docs-dir", "Docs"], root, check=False)
    run(["git", "add", "Docs"], root, check=False)
    status = run(["git", "status", "--porcelain"], root, check=False)
    if status.stdout.strip():
        run(["make", "identity"], root)
        body = (
            f"- Restore {target} as the active published release.\n"
            "- Regenerate the documentation feeds so subscribers receive the restored artifact."
        )
        run(["git", "commit", "--no-verify", "-m", f"chore(release): restore {version}", "-m", body], root)
    if args.push:
        branch = run(["git", "rev-parse", "--abbrev-ref", "HEAD"], root).stdout.strip()
        run(["git", "push", "origin", branch], root)
    return 0


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="release_train.py",
        description="Promote the IyanZign release train and roll back published releases.",
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    promote_parser = subparsers.add_parser("promote", help="Advance VERSION and tag the next release")
    promote_parser.add_argument("--channel", required=True, choices=CHANNELS, help="Target release channel")
    promote_parser.add_argument("--version", default=None, help="Explicit version to promote (defaults to the next channel version)")
    promote_parser.add_argument("--date", default=None, help="Changelog date as YYYY-MM-DD (default: today UTC)")
    promote_parser.add_argument("--push", action="store_true", help="Push the branch and tag after committing")
    promote_parser.add_argument("--dry-run", action="store_true", help="Print the promotion without changing files")
    promote_parser.add_argument(
        "--skip-publish-check",
        action="store_true",
        help="Create the tag without first verifying that the release is published (unsafe)",
    )

    rollback_parser = subparsers.add_parser("rollback", help="Restore a published tag as the active release")
    rollback_parser.add_argument("--target-version", required=True, help="Tag to restore, for example v1.0.0-beta.1")
    rollback_parser.add_argument("--push", action="store_true", help="Push the branch after regenerating feeds")
    rollback_parser.add_argument("--dry-run", action="store_true", help="Print the rollback without changing anything")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    root = Path.cwd()
    if not (root / ".git").exists():
        print("error: run this script from the repository root", file=sys.stderr)
        return 2
    try:
        if args.command == "promote":
            return promote(args, root)
        if args.command == "rollback":
            return rollback(args, root)
    except ReleaseTrainError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    print(f"error: unknown command {args.command!r}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())