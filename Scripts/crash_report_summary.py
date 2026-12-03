#!/usr/bin/env python3
"""Summarize macOS and Simulator ``.ips`` crash reports.

The CI workflow uses this to place the crashing thread and application-specific
message in check annotations, which are available even when job logs and
artifact blobs are not reachable from the calling environment.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

MAX_FRAMES = 16
MAX_REPORTS = 3


def text(value: Any) -> str:
    """Render a JSON value as a single line."""
    if isinstance(value, str):
        return value
    return json.dumps(value, sort_keys=True)


def load_report(path: Path) -> dict[str, Any] | None:
    """Load an ``.ips`` report, including the two-object variant."""
    try:
        raw = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError):
        return None
    candidates = [raw]
    if "\n" in raw:
        candidates.append(raw.split("\n", 1)[1])
    for candidate in candidates:
        try:
            value = json.loads(candidate)
        except json.JSONDecodeError:
            continue
        if isinstance(value, dict) and "threads" in value:
            return value
    return None


def summarize(path: Path) -> list[str]:
    """Return the exception, application message, and crashing frames."""
    report = load_report(path)
    if report is None:
        return []
    exception = report.get("exception", {})
    termination = report.get("termination", {})
    header = f"{path.name}: {text(exception)} {text(termination)}"
    lines = [header]
    asi = report.get("asi", {})
    if isinstance(asi, dict):
        for key, value in asi.items():
            if isinstance(value, list):
                lines.extend(f"ASI {key}: {item}" for item in value)
            else:
                lines.append(f"ASI {key}: {text(value)}")
    threads = report.get("threads", [])
    faulting = report.get("faultingThread", 0)
    thread = None
    if isinstance(threads, list) and threads:
        if isinstance(faulting, int) and 0 <= faulting < len(threads):
            thread = threads[faulting]
        else:
            thread = next(
                (candidate for candidate in threads if candidate.get("triggered")),
                threads[0],
            )
    if isinstance(thread, dict):
        frames = thread.get("frames", [])
        for frame in frames[:MAX_FRAMES]:
            if not isinstance(frame, dict):
                continue
            symbol = frame.get("symbol") or frame.get("sourceSymbol") or "?"
            image = frame.get("imageName") or frame.get("image") or ""
            lines.append(f"frame: {image} {symbol}")
    return lines


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(f"usage: {argv[0]} <DiagnosticReports directory>", file=sys.stderr)
        return 2
    directory = Path(argv[1])
    reports = sorted(
        (
            path
            for path in directory.iterdir()
            if path.is_file()
            and path.suffix in {".ips", ".crash"}
            and path.name.startswith("IyanZign")
        ),
        key=lambda path: path.stat().st_mtime,
        reverse=True,
    )
    for report in reports[:MAX_REPORTS]:
        lines = summarize(report)
        if lines:
            print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
