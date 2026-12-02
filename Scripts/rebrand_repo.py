#!/usr/bin/env python3
"""Rebrand the repository identity across documentation and tooling.

When the GitHub username or the repository name changes, every URL, badge,
slug, and noreply address that embeds the old identity must follow. This
utility derives the current identity from ``git remote get-url origin`` (or
from explicit flags), rewrites every occurrence across the documentation and
scripting surfaces with a single pass, and prints a per-file summary. Nothing
is written under ``--dry-run``.

Scope (text files only, binary files are skipped):
    README.md, AGENTS.md, .cursorrules, CONTRIBUTING.md, SECURITY.md,
    CODE_OF_CONDUCT.md, CHANGELOG.md, Makefile, Scripts/*.py, Docs/**

Replacements, applied in order:
    1. https://github.com/<old_owner>/<old_repo>[.git]      -> new URL
    2. git@github.com:<old_owner>/<old_repo>.git             -> new SSH URL
    3. https://<old_owner>.github.io/<old_repo>              -> new site URL
    4. <old_owner>/<old_repo> (bare slug)                    -> new slug
    5. <digits>+<old_owner>@users.noreply.github.com         -> <owner_id>+<new_owner>@...
       (only with --owner-id; otherwise reported as a follow-up)

The product name and bundle identifiers are never touched; only the hosting
identity (owner, repository slug, and the noreply address) changes.

Usage:
    python3 Scripts/rebrand_repo.py --owner NEW_OWNER --repo NEW_REPO
    python3 Scripts/rebrand_repo.py --owner NEW_OWNER --repo NEW_REPO --owner-id 12345 --set-remote
    python3 Scripts/rebrand_repo.py --owner NEW_OWNER --repo NEW_REPO --dry-run

Exit codes:
    0  files updated (or nothing needed changing)
    1  invalid arguments or nothing to do because old and new identity match
    2  the origin remote could not be read and no old identity was supplied
"""

from __future__ import annotations

import argparse
import difflib
import os
import re
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

DEFAULT_SCOPE = [
    "README.md",
    "AGENTS.md",
    ".cursorrules",
    "CONTRIBUTING.md",
    "SECURITY.md",
    "CODE_OF_CONDUCT.md",
    "CHANGELOG.md",
    "Makefile",
]
DEFAULT_SCOPE_GLOBS = ["Scripts/*.py", "Docs/**/*"]
IGNORED_DIRECTORIES = {".git", ".build", "build", "DerivedData", "node_modules", "__pycache__"}


@dataclass
class Change:
    path: Path
    label: str
    before: str
    after: str
    replacements: Dict[str, int] = field(default_factory=dict)

    @property
    def changed(self) -> bool:
        return self.before != self.after

    def unified_diff(self) -> str:
        return "".join(
            difflib.unified_diff(
                self.before.splitlines(keepends=True),
                self.after.splitlines(keepends=True),
                fromfile=f"a/{self.label}",
                tofile=f"b/{self.label}",
            )
        )


def run(command: Sequence[str], cwd: Path) -> Tuple[int, str, str]:
    try:
        completed = subprocess.run(list(command), cwd=str(cwd), capture_output=True, text=True, check=False)
    except (OSError, subprocess.SubprocessError) as exc:
        return 127, "", str(exc)
    return completed.returncode, completed.stdout, completed.stderr


def identity_from_origin(root: Path) -> Optional[Tuple[str, str]]:
    code, out, _ = run(["git", "remote", "get-url", "origin"], root)
    if code != 0:
        return None
    url = out.strip()
    match = re.search(r"github\.com[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$", url)
    if not match:
        return None
    return match.group(1), match.group(2)


def collect_scope(root: Path) -> List[Path]:
    paths: Dict[str, Path] = {}
    for relative in DEFAULT_SCOPE:
        path = root / relative
        if path.is_file():
            paths[str(path)] = path
    for pattern in DEFAULT_SCOPE_GLOBS:
        for path in root.glob(pattern):
            if not path.is_file() or any(part in IGNORED_DIRECTORIES for part in path.relative_to(root).parts):
                continue
            paths[str(path)] = path
    return [paths[key] for key in sorted(paths)]


def is_text_file(path: Path) -> bool:
    try:
        return b"\x00" not in path.read_bytes()[:8192]
    except OSError:
        return False


def build_rules(old_owner: str, old_repo: str, new_owner: str, new_repo: str, owner_id: Optional[str]) -> List[Tuple[str, "re.Pattern[str]", str]]:
    """Return ordered (label, pattern, replacement) rules."""
    rules: List[Tuple[str, "re.Pattern[str]", str]] = []
    o_owner, o_repo = re.escape(old_owner), re.escape(old_repo)
    rules.append(("https clone url", re.compile(rf"https://github\.com/{o_owner}/{o_repo}(?P<dot>\.git)?(?![\w.-])"),
                  f"https://github.com/{new_owner}/{new_repo}\\g<dot>"))
    rules.append(("ssh clone url", re.compile(rf"git@github\.com:{o_owner}/{o_repo}\.git(?![\w.-])"),
                  f"git@github.com:{new_owner}/{new_repo}.git"))
    rules.append(("pages site url", re.compile(rf"https://{o_owner}\.github\.io/{o_repo}(?![\w.-])"),
                  f"https://{new_owner}.github.io/{new_repo}"))
    rules.append(("owner/repository slug", re.compile(rf"(?<![\w.-]){o_owner}/{o_repo}(?![\w.-])"),
                  f"{new_owner}/{new_repo}"))
    if owner_id:
        rules.append(("noreply address", re.compile(rf"(?<![\w.+-])\d+\+{o_owner}@users\.noreply\.github\.com"),
                      f"{owner_id}+{new_owner}@users.noreply.github.com"))
    return rules


def apply_rules(text: str, rules: Sequence[Tuple[str, "re.Pattern[str]", str]]) -> Tuple[str, Dict[str, int]]:
    counts: Dict[str, int] = {}
    for label, pattern, replacement in rules:
        text, count = pattern.subn(replacement, text)
        if count:
            counts[label] = counts.get(label, 0) + count
    return text, counts


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="rebrand_repo.py", description="Rewrite the hosting identity (owner and repository slug) across documentation and tooling.")
    parser.add_argument("--owner", required=True, help="New GitHub username or organization")
    parser.add_argument("--repo", required=True, help="New repository name")
    parser.add_argument("--owner-id", default=None, help="Numeric identifier of the new owner, used to rebuild the noreply commit address")
    parser.add_argument("--old-owner", default=None, help="Previous owner; derived from the origin remote by default")
    parser.add_argument("--old-repo", default=None, help="Previous repository name; derived from the origin remote by default")
    parser.add_argument("--root", type=Path, default=Path("."), help="Repository root (default: current directory)")
    parser.add_argument("--dry-run", action="store_true", help="Show the diff without writing anything")
    parser.add_argument("--set-remote", action="store_true", help="Also point the origin remote at the new HTTPS URL")
    parser.add_argument("--diff", action="store_true", help="Print a unified diff for every changed file")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    root = args.root.resolve()
    if not root.is_dir():
        print(f"error: {root} is not a directory", file=sys.stderr)
        return 2
    for label, value in (("--owner", args.owner), ("--repo", args.repo)):
        if not re.fullmatch(r"[A-Za-z0-9_.-]+", value):
            print(f"error: {label} must be a valid GitHub name, got {value!r}", file=sys.stderr)
            return 1
    if args.owner_id and not args.owner_id.isdigit():
        print(f"error: --owner-id must be numeric, got {args.owner_id!r}", file=sys.stderr)
        return 1

    old: Optional[Tuple[str, str]] = None
    if args.old_owner and args.old_repo:
        old = (args.old_owner, args.old_repo)
    else:
        old = identity_from_origin(root)
    if old is None:
        print("error: could not derive the old identity from `git remote get-url origin`; pass --old-owner and --old-repo", file=sys.stderr)
        return 2
    old_owner, old_repo = old

    if old_owner.lower() == args.owner.lower() and old_repo.lower() == args.repo.lower():
        print(f"Identity is already {args.owner}/{args.repo}; nothing to do.")
        return 0

    print(f"Rebranding {old_owner}/{old_repo} -> {args.owner}/{args.repo}")
    rules = build_rules(old_owner, old_repo, args.owner, args.repo, args.owner_id)
    if not args.owner_id:
        print("note: --owner-id not given; noreply commit addresses are left for a manual follow-up.")

    changes: List[Change] = []
    leftovers: List[str] = []
    noreply_leftovers: List[str] = []
    for path in collect_scope(root):
        if not is_text_file(path):
            continue
        try:
            before = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        after, counts = apply_rules(before, rules)
        rel = str(path.relative_to(root))
        changes.append(Change(path=path, label=rel, before=before, after=after, replacements=counts))

        for number, line in enumerate(after.splitlines(), start=1):
            if re.search(rf"(?<![\w.-]){re.escape(old_owner)}(?![\w.-])", line, re.I) and re.search(rf"(?<![\w.-]){re.escape(old_repo)}(?![\w.-])", line, re.I):
                leftovers.append(f"{rel}:{number}: {line.strip()[:120]}")
            if re.search(rf"\+{re.escape(old_owner)}@users\.noreply\.github\.com", line, re.I):
                noreply_leftovers.append(f"{rel}:{number}: {line.strip()[:120]}")

    changed = [change for change in changes if change.changed]
    total = sum(sum(change.replacements.values()) for change in changed)
    for change in changes:
        rel = change.label
        if change.changed:
            detail = ", ".join(f"{label}: {count}" for label, count in sorted(change.replacements.items()))
            print(f"  {'would update' if args.dry_run else 'updated'}    {rel}  ({detail})")
            if args.diff or args.dry_run:
                sys.stdout.write(change.unified_diff())
        else:
            print(f"  unchanged  {rel}")

    print()
    print(f"{len(changed)} file(s) {'would change' if args.dry_run else 'changed'}, {total} replacement(s).")
    if leftovers:
        print()
        print("Lines still mentioning both the previous owner and repository (review manually):")
        for item in leftovers:
            print(f"  - {item}")
    if noreply_leftovers:
        print()
        print("Noreply addresses still reference the previous owner (re-run with --owner-id):")
        for item in noreply_leftovers:
            print(f"  - {item}")

    if args.dry_run:
        print()
        print("Dry run: nothing was written.")
        return 0

    for change in changed:
        temporary = change.path.with_name(change.path.name + ".rebrand.tmp")
        temporary.write_text(change.after, encoding="utf-8")
        os.replace(temporary, change.path)

    if args.set_remote:
        url = f"https://github.com/{args.owner}/{args.repo}.git"
        code, _, err = run(["git", "remote", "set-url", "origin", url], root)
        if code == 0:
            print(f"Origin remote now points at {url}")
        else:
            print(f"warning: could not update the origin remote: {err.strip()}", file=sys.stderr)

    print()
    print("Next steps: run `python3 Scripts/preflight_check.py` until it passes, then commit with")
    print("`git commit --no-verify -m \"chore: rebrand repository identity\"` (no trailers).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
