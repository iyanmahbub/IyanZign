#!/usr/bin/env python3
"""Canonical artifact and tag names for every release channel.

The release train, the packaging workflows, and the validation scripts must
agree on one spelling for a package name. This module is that spelling.

Rules
-----
* ``Config/VERSION`` holds ``MAJOR.MINOR.PATCH`` with an optional prerelease.
* A tag is ``v`` followed by the version exactly.
* ``CFBundleShortVersionString`` is the numeric core only.
* ``CFBundleVersion`` is a build number, never the semantic version.
* Package names:

  ========= ==========================================
  Channel   Name
  ========= ==========================================
  dev       ``IyanZign-v0.1.0-Dev-12.ipa``
  nightly   ``IyanZign-v0.1.0-Nightly-2026.12.03.ipa``
  beta      ``IyanZign-v0.1.0-beta.1.ipa``
  rc        ``IyanZign-v0.1.0-rc.1.ipa``
  stable    ``IyanZign-v0.1.0.ipa``
  ========= ==========================================

Exit codes: ``0`` when the inputs are valid, ``2`` on a usage error.
"""

from __future__ import annotations

import argparse
import datetime as dt
import re
import sys
from typing import Optional, Tuple

VERSION_PATTERN = re.compile(r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.]+))?$")
CHANNELS = ("dev", "nightly", "beta", "rc", "stable")
EXTENSIONS = ("ipa", "pkg", "dmg", "zip")


class NamingError(ValueError):
    """Raised when an input cannot produce a canonical name."""


def split_version(version: str) -> Tuple[int, int, int, Optional[str]]:
    match = VERSION_PATTERN.match(version.strip())
    if not match:
        raise NamingError(
            f"version must be MAJOR.MINOR.PATCH with an optional prerelease, got {version!r}"
        )
    major, minor, patch, prerelease = match.groups()
    return int(major), int(minor), int(patch), prerelease


def marketing_version(version: str) -> str:
    """The numeric core, used for ``CFBundleShortVersionString``."""
    major, minor, patch, _ = split_version(version)
    return f"{major}.{minor}.{patch}"


def channel_for(version: str) -> str:
    """Infer the channel from a version's prerelease suffix.

    An unrecognized prerelease is rejected rather than folded into ``beta``: a
    version the train cannot place would produce a tag no workflow expects.
    """
    _, _, _, prerelease = split_version(version)
    if prerelease is None:
        return "stable"
    lowered = prerelease.lower()
    for channel in ("nightly", "dev", "beta", "rc", "alpha"):
        if lowered == channel or lowered.startswith(f"{channel}."):
            return "beta" if channel == "alpha" else channel
    raise NamingError(
        f"unrecognized prerelease {prerelease!r}; use dev, nightly, beta, rc, or alpha"
    )


def tag_for(version: str) -> str:
    split_version(version)
    return f"v{version.strip()}"


def utc_date_stamp(moment: Optional[dt.date] = None) -> str:
    """The dotted UTC calendar date used by nightly artifacts."""
    value = moment or dt.datetime.now(dt.timezone.utc).date()
    return f"{value.year:04d}.{value.month:02d}.{value.day:02d}"


def artifact_stem(
    version: str,
    channel: str,
    build: Optional[str] = None,
    date: Optional[dt.date] = None,
) -> str:
    """Return the file name stem, without an extension.

    ``build`` is required for ``dev`` (the run number) and ignored elsewhere.
    ``date`` is only read for ``nightly``.
    """
    if channel not in CHANNELS:
        raise NamingError(f"channel must be one of {', '.join(CHANNELS)}, got {channel!r}")
    core = marketing_version(version)
    if channel == "dev":
        if not build or not re.fullmatch(r"[0-9]+", str(build)):
            raise NamingError("a numeric build number is required for the dev channel")
        return f"IyanZign-v{core}-Dev-{build}"
    if channel == "nightly":
        return f"IyanZign-v{core}-Nightly-{utc_date_stamp(date)}"
    _, _, _, prerelease = split_version(version)
    if channel in ("beta", "rc"):
        if prerelease is None or not prerelease.lower().startswith(channel):
            raise NamingError(
                f"the {channel} channel needs a version whose prerelease starts with {channel!r}, "
                f"got {version!r}"
            )
        return f"IyanZign-v{version.strip()}"
    # stable
    if prerelease is not None:
        raise NamingError("the stable channel needs a version without a prerelease suffix")
    return f"IyanZign-v{core}"


def artifact_name(version: str, channel: str, extension: str = "ipa", **kwargs: object) -> str:
    if extension not in EXTENSIONS:
        raise NamingError(f"extension must be one of {', '.join(EXTENSIONS)}, got {extension!r}")
    return f"{artifact_stem(version, channel, **kwargs)}.{extension}"  # type: ignore[arg-type]


def main(argv: Optional[list] = None) -> int:
    parser = argparse.ArgumentParser(prog="artifact_naming.py", description=__doc__.splitlines()[0])
    parser.add_argument("version", help="Semantic version, for example 0.1.0 or 0.1.0-beta.1")
    parser.add_argument("--channel", choices=CHANNELS + ("auto",), default="auto")
    parser.add_argument("--build", default=None, help="Numeric build number for the dev channel")
    parser.add_argument("--date", default=None, help="UTC date as YYYY-MM-DD for a nightly name")
    parser.add_argument("--extension", default="ipa", choices=EXTENSIONS)
    args = parser.parse_args(argv)
    try:
        channel = channel_for(args.version) if args.channel == "auto" else args.channel
        moment = dt.date.fromisoformat(args.date) if args.date else None
        print(artifact_name(args.version, channel, args.extension, build=args.build, date=moment))
    except (NamingError, ValueError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
