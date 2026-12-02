#!/usr/bin/env python3
"""Synchronize the hosting identity across documentation and tooling.

When the GitHub username or the repository name changes, every URL, badge,
slug, and noreply address that embeds the old identity must follow. This
utility detects the identity the repository content currently references,
compares it with the identity the repository actually has, and rewrites every
occurrence in a single pass. Continuous integration runs it on every push to
``main`` and on pull requests, so a rename or transfer synchronizes the whole
repository automatically.

Target identity (what the repository is called now), in order of precedence:
    1. --owner and --repo
    2. the GITHUB_REPOSITORY environment variable (``owner/slug``)
    3. ``git remote get-url origin``

Source identity (what the content still references), in order of precedence:
    1. --old-owner and --old-repo
    2. every ``github.com/<owner>/<repo>`` reference found in the scoped
       files; any reference that differs from the target counts as drift,
       and each distinct stale pair is rewritten

Scope (text files only, binary files are skipped):
    README.md, AGENTS.md, .cursorrules, CONTRIBUTING.md, SECURITY.md,
    CODE_OF_CONDUCT.md, CHANGELOG.md, Makefile, .github/**/*.md,
    .github/ISSUE_TEMPLATE/*.yml, Scripts/*.py, Docs/**

Replacements, applied in order for each stale identity:
    1. https://github.com/<old_owner>/<old_repo>[.git]      -> new URL
    2. git@github.com:<old_owner>/<old_repo>.git             -> new SSH URL
    3. https://<old_owner>.github.io/<old_repo>              -> new site URL
    4. <meta name="repository" content="<old_owner>/<old_repo>"> and the
       same tag with reversed attributes, plus data-repository attributes
    5. <old_owner>/<old_repo> (bare slug)                    -> new slug
    6. https://github.com/<old_owner> (profile links)        -> new profile
    7. <digits>+<old_owner>@users.noreply.github.com         -> <owner_id>+<new_owner>@...
       (only with --owner-id; otherwise reported as a follow-up)

The product name and bundle identifiers are never touched; only the hosting
identity (owner, repository slug, and the noreply address) changes.

Usage:
    python3 Scripts/rebrand_repo.py --owner NEW_OWNER --repo NEW_REPO
    python3 Scripts/rebrand_repo.py --owner NEW_OWNER --repo NEW_REPO --owner-id 12345 --set-remote
    python3 Scripts/rebrand_repo.py --check            # exit 1 when drift exists
    python3 Scripts/rebrand_repo.py --dry-run --diff   # show what would change

Exit codes:
    0  content already references the target, or files were updated
    1  --check found content that still references another identity
    2  invalid arguments, or no identity could be derived
"""

from __future__ import annotations

import argparse
import difflib
import os
import re
import subprocess
import sys
from collections import Counter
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
DEFAULT_SCOPE_GLOBS = [".github/**/*.md", ".github/ISSUE_TEMPLATE/*.yml", "Scripts/*.py", "Docs/**/*"]
IGNORED_DIRECTORIES = {".git", ".build", "build", "DerivedData", "node_modules", "__pycache__"}
GITHUB_REFERENCE = re.compile(r"github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)", re.I)
NAME_PATTERN = r"[A-Za-z0-9_.-]+"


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
    match = re.search(r"github\.com[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$", out.strip())
    if not match:
        return None
    return match.group(1), match.group(2)


def collect_scope(root: Path) -> List[Path]:
    """Scoped files, README.md and Docs/ first so detection prefers them."""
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
    ordered = sorted(paths.values(), key=lambda path: (0 if path.name == "README.md" else 1 if "Docs" in path.parts else 2, str(path)))
    return ordered


def read_text(path: Path) -> Optional[str]:
    try:
        if b"\x00" in path.read_bytes()[:8192]:
            return None
        return path.read_text(encoding="utf-8")
    except (UnicodeDecodeError, OSError):
        return None


def referenced_identities(files: Sequence[Tuple[Path, str]]) -> Counter:
    """Count every distinct ``owner/repo`` pair the scoped content references."""
    counts: Counter = Counter()
    for _, text in files:
        for match in GITHUB_REFERENCE.finditer(text):
            slug = re.sub(r"\.git$", "", match.group(2), flags=re.I)
            counts[(match.group(1), slug)] += 1
    return counts


def resolve_target(args: argparse.Namespace, root: Path) -> Optional[Tuple[str, str]]:
    if args.owner and args.repo:
        return args.owner, args.repo
    if bool(args.owner) != bool(args.repo):
        return None
    env = os.environ.get("GITHUB_REPOSITORY", "").strip()
    if "/" in env:
        owner, _, slug = env.partition("/")
        if owner and slug:
            return owner, slug
    return identity_from_origin(root)


def resolve_source(args: argparse.Namespace, root: Path, files: Sequence[Tuple[Path, str]], target: Tuple[str, str]) -> List[Tuple[str, str]]:
    """Every distinct identity the content references that is not the target."""
    if args.old_owner and args.old_repo:
        return [(args.old_owner, args.old_repo)]
    stale = [pair for pair, _ in referenced_identities(files).most_common() if pair[0].lower() != target[0].lower() or pair[1].lower() != target[1].lower()]
    if stale:
        return stale
    origin = identity_from_origin(root)
    return [origin] if origin and (origin[0].lower() != target[0].lower() or origin[1].lower() != target[1].lower()) else []


def build_rules(old_owner: str, old_repo: str, new_owner: str, new_repo: str, owner_id: Optional[str]) -> List[Tuple[str, "re.Pattern[str]", str]]:
    """Return ordered (label, pattern, replacement) rules for one stale identity."""
    rules: List[Tuple[str, "re.Pattern[str]", str]] = []
    o_owner, o_repo = re.escape(old_owner), re.escape(old_repo)
    rules.append(("https clone url", re.compile(rf"https://github\.com/{o_owner}/{o_repo}(?P<dot>\.git)?(?![\w.-])"),
                  f"https://github.com/{new_owner}/{new_repo}\\g<dot>"))
    rules.append(("ssh clone url", re.compile(rf"git@github\.com:{o_owner}/{o_repo}\.git(?![\w.-])"),
                  f"git@github.com:{new_owner}/{new_repo}.git"))
    rules.append(("pages site url", re.compile(rf"https://{o_owner}\.github\.io/{o_repo}(?![\w.-])"),
                  f"https://{new_owner}.github.io/{new_repo}"))
    rules.append(("repository meta tag", re.compile(rf'(<meta\b[^>]*\bname=["\']repository["\'][^>]*\bcontent=["\']){o_owner}/{o_repo}(["\'])', re.I),
                  f"\\g<1>{new_owner}/{new_repo}\\g<2>"))
    rules.append(("repository meta tag", re.compile(rf'(<meta\b[^>]*\bcontent=["\']){o_owner}/{o_repo}(["\'][^>]*\bname=["\']repository["\'])', re.I),
                  f"\\g<1>{new_owner}/{new_repo}\\g<2>"))
    rules.append(("data-repository attribute", re.compile(rf"(\bdata-repository=[\"']){o_owner}/{o_repo}([\"'])", re.I),
                  f"\\g<1>{new_owner}/{new_repo}\\g<2>"))
    rules.append(("owner/repository slug", re.compile(rf"(?<![\w.-]){o_owner}/{o_repo}(?![\w.-])"),
                  f"{new_owner}/{new_repo}"))
    rules.append(("owner profile url", re.compile(rf"https://github\.com/{o_owner}(?![\w./-])"),
                  f"https://github.com/{new_owner}"))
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
    parser = argparse.ArgumentParser(prog="rebrand_repo.py", description="Synchronize the hosting identity (owner and repository slug) across documentation and tooling.")
    parser.add_argument("--owner", help="New GitHub username or organization (default: GITHUB_REPOSITORY, else the origin remote)")
    parser.add_argument("--repo", help="New repository name (default: GITHUB_REPOSITORY, else the origin remote)")
    parser.add_argument("--owner-id", default=None, help="Numeric identifier of the new owner, used to rebuild the noreply commit address")
    parser.add_argument("--old-owner", default=None, help="Previous owner; detected from the content by default")
    parser.add_argument("--old-repo", default=None, help="Previous repository name; detected from the content by default")
    parser.add_argument("--root", type=Path, default=Path("."), help="Repository root (default: current directory)")
    parser.add_argument("--check", action="store_true", help="Report whether any scoped content references another identity; exit 1 when it does; write nothing")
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
    for label, value in (("--owner", args.owner), ("--repo", args.repo), ("--old-owner", args.old_owner), ("--old-repo", args.old_repo)):
        if value is not None and not re.fullmatch(NAME_PATTERN, value):
            print(f"error: {label} must be a valid GitHub name, got {value!r}", file=sys.stderr)
            return 2
    if args.owner_id and not args.owner_id.isdigit():
        print(f"error: --owner-id must be numeric, got {args.owner_id!r}", file=sys.stderr)
        return 2

    target = resolve_target(args, root)
    if target is None:
        print("error: give both --owner and --repo, or set GITHUB_REPOSITORY, or configure a GitHub origin remote", file=sys.stderr)
        return 2
    new_owner, new_repo = target

    files: List[Tuple[Path, str]] = []
    for path in collect_scope(root):
        text = read_text(path)
        if text is not None:
            files.append((path, text))
    sources = resolve_source(args, root, files, target)

    if not sources:
        print(f"Content already references {new_owner}/{new_repo}; nothing to synchronize.")
        return 0

    described = ", ".join(f"{owner}/{repo}" for owner, repo in sources)
    if args.check:
        print(f"Repository is {new_owner}/{new_repo} but content still references {described}; synchronization required.")
        return 1

    print(f"Synchronizing {described} -> {new_owner}/{new_repo}")
    if not args.owner_id:
        print("note: --owner-id not given; noreply commit addresses are left for a manual follow-up.")

    rule_sets = [build_rules(owner, repo, new_owner, new_repo, args.owner_id) for owner, repo in sources]
    changes: List[Change] = []
    leftovers: List[str] = []
    noreply_leftovers: List[str] = []
    for path, before in files:
        after = before
        counts: Dict[str, int] = {}
        for rules in rule_sets:
            after, applied = apply_rules(after, rules)
            for label, count in applied.items():
                counts[label] = counts.get(label, 0) + count
        rel = str(path.relative_to(root))
        changes.append(Change(path=path, label=rel, before=before, after=after, replacements=counts))
        for number, line in enumerate(after.splitlines(), start=1):
            if re.search(rf"(?<![\w.-]){re.escape(new_owner)}(?![\w.-])", line, re.I):
                continue
            for owner, repo in sources:
                if re.search(rf"(?<![\w.-]){re.escape(owner)}(?![\w.-])", line, re.I) and re.search(rf"(?<![\w.-]){re.escape(repo)}(?![\w.-])", line, re.I):
                    leftovers.append(f"{rel}:{number}: {line.strip()[:120]}")
                if re.search(rf"\+{re.escape(owner)}@users\.noreply\.github\.com", line, re.I):
                    noreply_leftovers.append(f"{rel}:{number}: {line.strip()[:120]}")

    changed = [change for change in changes if change.changed]
    total = sum(sum(change.replacements.values()) for change in changed)
    for change in changes:
        if change.changed:
            detail = ", ".join(f"{label}: {count}" for label, count in sorted(change.replacements.items()))
            print(f"  {'would update' if args.dry_run else 'updated'}    {change.label}  ({detail})")
            if args.diff or args.dry_run:
                sys.stdout.write(change.unified_diff())
        else:
            print(f"  unchanged  {change.label}")

    print()
    print(f"{len(changed)} file(s) {'would change' if args.dry_run else 'changed'}, {total} replacement(s).")
    if leftovers:
        print()
        print("Lines still mentioning a previous owner and repository (review manually):")
        for item in leftovers:
            print(f"  - {item}")
    if noreply_leftovers:
        print()
        print("Noreply addresses still reference a previous owner (re-run with --owner-id):")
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
        url = f"https://github.com/{new_owner}/{new_repo}.git"
        code, _, err = run(["git", "remote", "set-url", "origin", url], root)
        if code == 0:
            print(f"Origin remote now points at {url}")
        else:
            print(f"warning: could not update the origin remote: {err.strip()}", file=sys.stderr)

    print()
    print("Next steps: run `python3 Scripts/preflight_check.py` until it passes, then commit with")
    print("`git commit --no-verify -m \"chore: synchronize repository identity\" -m \"- ...\"` (structured message, no trailers).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
