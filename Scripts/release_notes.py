#!/usr/bin/env python3
"""Generate Markdown release notes for IyanZign from conventional commit history.

The generator walks the commit range between two Git references, groups
conventional commits by type, surfaces breaking changes, lists contributors,
and renders a Markdown document suitable for a GitHub Release. It only reads
the repository and never mutates it.

Examples:
    python3 Scripts/release_notes.py --from v0.0.1 --to v0.1.0 --version 0.1.0
    python3 Scripts/release_notes.py --version 0.1.0 --output .build/notes.md
    python3 Scripts/release_notes.py --check

Exit codes:
    0  notes generated (or, with --check, the range contains commits)
    1  --check/--fail-on-empty found no commits in the range
    2  usage error or Git failure
"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import re
import subprocess
import sys
from collections import OrderedDict
from dataclasses import dataclass, field
from pathlib import Path
from typing import List, Optional, Sequence

FIELD_SEP = "\x1f"
RECORD_SEP = "\x1e"

CONVENTIONAL = re.compile(
    r"^(?P<type>[a-z]+)(?:\((?P<scope>[^)]*)\))?(?P<breaking>!)?:\s+(?P<subject>.+)$"
)
BREAKING_FOOTER = re.compile(r"^BREAKING[ -]CHANGE:\s*(?P<text>.*)$", re.IGNORECASE)

# Section order and titles. Types absent from this mapping fall under
# "Other Changes".
SECTIONS: "OrderedDict[str, str]" = OrderedDict(
    [
        ("feat", "Features"),
        ("fix", "Bug Fixes"),
        ("perf", "Performance"),
        ("refactor", "Refactoring"),
        ("docs", "Documentation"),
        ("test", "Tests"),
        ("build", "Build System"),
        ("ci", "Continuous Integration"),
        ("chore", "Maintenance"),
    ]
)
OTHER_SECTION = "Other Changes"

APP_NAME = "IyanZign"


class GitError(RuntimeError):
    """Raised when a Git command cannot be executed or reports an error."""


@dataclass
class Commit:
    """A single parsed commit."""

    sha: str
    author_name: str
    author_email: str
    subject: str
    body: str
    parents: Sequence[str]
    type: Optional[str] = None
    scope: Optional[str] = None
    breaking: bool = False
    breaking_notes: List[str] = field(default_factory=list)

    @property
    def short_sha(self) -> str:
        return self.sha[:7]

    @property
    def is_merge(self) -> bool:
        return len(self.parents) > 1

    def classify(self) -> None:
        match = CONVENTIONAL.match(self.subject.strip())
        if match:
            self.type = match.group("type").lower()
            self.scope = (match.group("scope") or "").strip() or None
            self.breaking = match.group("breaking") == "!"
            self.subject = match.group("subject").strip()

        paragraphs = [p.strip() for p in re.split(r"\n\s*\n", self.body.strip()) if p.strip()]
        for paragraph in paragraphs:
            first_line = paragraph.splitlines()[0]
            footer = BREAKING_FOOTER.match(first_line)
            if footer:
                self.breaking = True
                note = footer.group("text").strip()
                remainder = "\n".join(paragraph.splitlines()[1:]).strip()
                if remainder:
                    note = f"{note}\n{remainder}" if note else remainder
                if note:
                    self.breaking_notes.append(note)


def run_git(args: Sequence[str], cwd: Path) -> str:
    """Run a Git command and return its standard output."""
    command = ["git", *args]
    try:
        completed = subprocess.run(
            command,
            cwd=str(cwd),
            check=True,
            capture_output=True,
            text=True,
        )
    except FileNotFoundError as exc:
        raise GitError("git is not installed or not on PATH") from exc
    except subprocess.CalledProcessError as exc:
        stderr = (exc.stderr or "").strip()
        raise GitError(f"{' '.join(command)} failed: {stderr}") from exc
    return completed.stdout


REMOTE_REPOSITORY = re.compile(r"github\.com[:/]([^/:]+)/([^/]+?)(?:\.git)?/?$")


def default_repository(cwd: Path) -> str:
    """Owner/name from the environment, else the origin remote; never hardcoded."""
    from_env = os.environ.get("GITHUB_REPOSITORY")
    if from_env:
        return from_env
    try:
        url = run_git(["remote", "get-url", "origin"], cwd).strip()
    except GitError:
        return ""
    match = REMOTE_REPOSITORY.search(url)
    return f"{match.group(1)}/{match.group(2)}" if match else ""


def resolve_previous_tag(to_ref: str, cwd: Path) -> Optional[str]:
    """Return the closest `v*` tag reachable from the parent of ``to_ref``."""
    try:
        output = run_git(
            ["describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", f"{to_ref}^"],
            cwd,
        ).strip()
    except GitError:
        return None
    return output or None


def collect_commits(rev_range: str, cwd: Path, include_merges: bool) -> List[Commit]:
    """Parse ``git log`` output for ``rev_range`` into :class:`Commit` records."""
    fmt = FIELD_SEP.join(["%H", "%an", "%ae", "%P", "%s", "%b"])
    output = run_git(
        [
            "log",
            "--no-color",
            f"--format={fmt}{RECORD_SEP}",
            "--no-merges" if not include_merges else "--merges",
            rev_range,
        ],
        cwd,
    )
    commits: List[Commit] = []
    for record in output.split(RECORD_SEP):
        record = record.strip("\n")
        if not record:
            continue
        parts = record.split(FIELD_SEP)
        if len(parts) < 6:
            continue
        sha, author_name, author_email, parents, subject, body = parts[:6]
        commit = Commit(
            sha=sha.strip(),
            author_name=author_name.strip(),
            author_email=author_email.strip(),
            subject=subject.strip(),
            body=body,
            parents=[p for p in parents.strip().split() if p],
        )
        commit.classify()
        commits.append(commit)
    return commits


def group_by_section(commits: Sequence[Commit], conventional_only: bool) -> "OrderedDict[str, List[Commit]]":
    """Group commits into ordered sections by conventional type."""
    grouped: "OrderedDict[str, List[Commit]]" = OrderedDict()
    for title in SECTIONS.values():
        grouped[title] = []
    grouped[OTHER_SECTION] = []

    for commit in commits:
        if commit.type is None:
            if conventional_only:
                continue
            grouped[OTHER_SECTION].append(commit)
            continue
        title = SECTIONS.get(commit.type)
        if title is None:
            if conventional_only:
                continue
            grouped[OTHER_SECTION].append(commit)
            continue
        grouped[title].append(commit)

    return OrderedDict((title, items) for title, items in grouped.items() if items)


def sanitize(text: str) -> str:
    """Collapse whitespace so a subject never breaks the Markdown list item."""
    return re.sub(r"\s+", " ", text).strip()


def render_entry(commit: Commit, include_hashes: bool) -> str:
    scope = f"**{commit.scope}**: " if commit.scope else ""
    line = f"- {scope}{sanitize(commit.subject)}"
    if include_hashes:
        line += f" (`{commit.short_sha}`)"
    if commit.breaking and commit.breaking_notes:
        for note in commit.breaking_notes:
            flattened = sanitize(note)
            line += f"\n  - Breaking: {flattened}"
    return line


def brand_banner(repo: Optional[str], logo_url: Optional[str] = None) -> str:
    """Return the centered brand banner shown at the top of every release."""
    if logo_url:
        source = logo_url
    elif repo and "/" in repo:
        owner, name = repo.split("/", 1)
        source = f"https://{owner}.github.io/{name}/assets/logo.svg"
    else:
        source = "Docs/assets/logo.svg"
    return (
        '<div align="center">\n'
        f'  <img src="{source}" alt="{APP_NAME}" width="96" height="96">\n'
        "</div>"
    )


def render(
    commits: Sequence[Commit],
    version: Optional[str],
    from_ref: Optional[str],
    to_ref: str,
    repo: Optional[str],
    release_date: dt.date,
    include_hashes: bool,
    include_contributors: bool,
    heading_level: int,
    conventional_only: bool,
    logo_url: Optional[str] = None,
) -> str:
    """Render the final Markdown document."""
    hashes = "#" * heading_level
    title = f"{APP_NAME} {version}" if version else f"{APP_NAME} {to_ref}"
    lines: List[str] = [brand_banner(repo, logo_url), "", f"{hashes} {title}", ""]

    meta: List[str] = [f"Released {release_date.isoformat()}"]
    meta.append(f"{len(commits)} commit{'s' if len(commits) != 1 else ''}")
    contributors = sorted({c.author_name for c in commits if c.author_name})
    if include_contributors:
        meta.append(f"{len(contributors)} contributor{'s' if len(contributors) != 1 else ''}")
    if repo and from_ref:
        meta.append(
            f"[Full changelog](https://github.com/{repo}/compare/{from_ref}...{to_ref})"
        )
    lines.append("_" + " · ".join(meta) + "_")
    lines.append("")

    breaking = [c for c in commits if c.breaking]
    if breaking:
        lines.append(f"{hashes}# Breaking Changes")
        lines.append("")
        for commit in breaking:
            scope = f"**{commit.scope}**: " if commit.scope else ""
            text = f"- {scope}{sanitize(commit.subject)}"
            if include_hashes:
                text += f" (`{commit.short_sha}`)"
            lines.append(text)
            for note in commit.breaking_notes:
                lines.append(f"  - {sanitize(note)}")
        lines.append("")

    grouped = group_by_section(commits, conventional_only)
    for title, items in grouped.items():
        lines.append(f"{hashes}# {title}")
        lines.append("")
        for commit in items:
            lines.append(render_entry(commit, include_hashes))
        lines.append("")

    if include_contributors and contributors:
        lines.append(f"{hashes}# Contributors")
        lines.append("")
        for name in contributors:
            lines.append(f"- {name}")
        lines.append("")

    text = "\n".join(lines).rstrip() + "\n"
    return text


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    default_version = None
    version_file = Path(os.environ.get("IYANZIGN_VERSION_FILE", "Config/VERSION"))
    if version_file.is_file():
        default_version = version_file.read_text(encoding="utf-8").strip() or None

    parser = argparse.ArgumentParser(
        prog="release_notes.py",
        description="Generate Markdown release notes for IyanZign from conventional commits.",
    )
    parser.add_argument("--from", dest="from_ref", help="Start reference (exclusive). Defaults to the previous v* tag.")
    parser.add_argument("--to", dest="to_ref", default="HEAD", help="End reference (inclusive). Defaults to HEAD.")
    parser.add_argument("--version", default=default_version, help="Version label for the heading. Defaults to the VERSION file.")
    parser.add_argument("--date", help="Release date as YYYY-MM-DD. Defaults to today (UTC).")
    parser.add_argument("--output", "-o", default="-", help="Output path, or '-' for standard output (default).")
    parser.add_argument("--repo", default=None, help="Owner/name used for the comparison link (default: GITHUB_REPOSITORY, else the origin remote).")
    parser.add_argument("--logo-url", default=None, help="Absolute URL of the brand mark used in the centered banner (default: the project site asset).")
    parser.add_argument("--repo-dir", default=".", help="Path to the Git repository (default: current directory).")
    parser.add_argument("--heading-level", type=int, default=2, choices=range(1, 5), help="Markdown heading level for the title (default: 2).")
    parser.add_argument("--include-hashes", dest="include_hashes", action="store_true", default=True, help="Append short commit hashes (default).")
    parser.add_argument("--no-include-hashes", dest="include_hashes", action="store_false", help="Omit commit hashes.")
    parser.add_argument("--include-contributors", dest="include_contributors", action="store_true", default=True, help="Append a contributors section (default).")
    parser.add_argument("--no-include-contributors", dest="include_contributors", action="store_false", help="Omit the contributors section.")
    parser.add_argument("--include-merges", action="store_true", help="Include merge commits.")
    parser.add_argument("--conventional-only", action="store_true", help="Only list conventional commits.")
    parser.add_argument("--fail-on-empty", action="store_true", help="Exit 1 when the range contains no commits.")
    parser.add_argument("--check", action="store_true", help="Alias for --fail-on-empty without writing output.")
    return parser.parse_args(argv)


def write_output(path: str, text: str) -> None:
    if path == "-":
        sys.stdout.write(text)
        return
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    temporary = target.with_suffix(target.suffix + ".tmp")
    temporary.write_text(text, encoding="utf-8")
    os.replace(temporary, target)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    cwd = Path(args.repo_dir).resolve()
    if not (cwd / ".git").exists():
        print(f"error: {cwd} is not a Git repository", file=sys.stderr)
        return 2
    repository = args.repo or default_repository(cwd)
    if not repository:
        print("error: --repo is required when GITHUB_REPOSITORY is unset and the origin remote is unavailable", file=sys.stderr)
        return 2

    release_date = dt.date.today()
    if args.date:
        try:
            release_date = dt.date.fromisoformat(args.date)
        except ValueError:
            print(f"error: --date must be YYYY-MM-DD, got {args.date!r}", file=sys.stderr)
            return 2

    try:
        from_ref = args.from_ref
        if from_ref is None:
            from_ref = resolve_previous_tag(args.to_ref, cwd)
        rev_range = f"{from_ref}..{args.to_ref}" if from_ref else args.to_ref
        commits = collect_commits(rev_range, cwd, args.include_merges)
    except GitError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    if not commits:
        if args.check or args.fail_on_empty:
            print(f"error: no commits found in range {rev_range}", file=sys.stderr)
            return 1
        print(f"warning: no commits found in range {rev_range}", file=sys.stderr)

    if args.check:
        return 0

    document = render(
        commits=commits,
        version=args.version,
        from_ref=from_ref,
        to_ref=args.to_ref,
        repo=repository,
        release_date=release_date,
        include_hashes=args.include_hashes,
        include_contributors=args.include_contributors,
        heading_level=args.heading_level,
        conventional_only=args.conventional_only,
        logo_url=args.logo_url,
    )
    try:
        write_output(args.output, document)
    except OSError as exc:
        print(f"error: cannot write output: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
