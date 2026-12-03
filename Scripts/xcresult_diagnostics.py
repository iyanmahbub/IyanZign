#!/usr/bin/env python3
"""Extract readable failures from an xcresulttool JSON export.

The reusable build workflow uses this to place test failure evidence in check
annotations when job logs and artifacts are not reachable from the caller.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

WANTED_KEYS = {
    "message",
    "testCaseName",
    "issueType",
    "title",
    "subtitle",
    "exceptionType",
    "terminationReason",
}
MAX_LINES = 200


def collect(value: Any, lines: list[str]) -> None:
    """Collect human-readable values from the xcresult JSON tree."""
    if isinstance(value, dict):
        for key, child in value.items():
            if (
                key in WANTED_KEYS
                and isinstance(child, dict)
                and isinstance(child.get("_value"), str)
            ):
                lines.append(f"{key}: {child['_value']}")
            else:
                collect(child, lines)
    elif isinstance(value, list):
        for child in value:
            collect(child, lines)


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(f"usage: {argv[0]} <xcresult.json> <output>", file=sys.stderr)
        return 2
    source, destination = Path(argv[1]), Path(argv[2])
    try:
        tree = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError):
        return 0
    lines: list[str] = []
    collect(tree, lines)
    with destination.open("a", encoding="utf-8") as handle:
        handle.write("\n".join(lines[:MAX_LINES]) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
