#!/usr/bin/env python3
"""Validate an exported IyanZign package before it is published.

The validator accepts ``.ipa`` archives, ``.zip`` archives produced by an
export step, or an unpacked ``.app`` bundle directory. It never modifies the
input and performs the following checks:

1. Archive integrity: a readable archive with exactly one
   ``Payload/<Name>.app`` bundle and no unexpected top-level entries.
2. Bundle metadata: ``Info.plist`` parses and every required key is present.
3. Identity: ``CFBundleIdentifier`` equals the expected bundle identifier.
4. Version: ``CFBundleShortVersionString`` equals the numeric core of the
   ``VERSION`` file and ``CFBundleVersion`` is numeric (and equals the expected
   build number when one is supplied). A prerelease suffix such as
   ``-beta.1`` is release metadata and is not part of the Apple bundle version.
5. Executable: ``CFBundleExecutable`` exists, is a Mach-O image (thin or
   universal), targets the requested platform, and carries a code signature
   load command in every slice. An unsigned sideload-ready package is
   accepted when ``--allow-unsigned`` is supplied.
6. Provisioning: ``embedded.mobileprovision`` exists and parses; its
   application identifier matches the bundle identifier and it has not
   expired. Unsigned sideload-ready packages carry no profile and are
   accepted when ``--allow-unsigned`` is supplied.
6a. Entitlements: any bundled entitlement declaration names the expected
    application identifier.
7. Hygiene: no resource-fork residue, no simulator-only platform slices for
   device builds, no development provisioning profiles for distribution
   builds unless explicitly allowed.
8. Signature: when the platform signing tool is available the bundle is
   verified with a deep, strict signature check.

Exit codes:
    0  every input passed validation
    1  at least one validation failure
    2  usage error, unreadable input, or unexpected I/O failure
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path, PurePosixPath
from typing import Dict, List, Optional, Protocol, Sequence

APP_NAME = "IyanZign"
DEFAULT_BUNDLE_ID = "com.iyanzign.app"

ALLOWED_ARCHIVE_ROOTS = {"Payload", "Symbols", "SwiftSupport", "BCSymbolMaps", "WatchKitSupport2"}
REQUIRED_INFO_KEYS = (
    "CFBundleIdentifier",
    "CFBundleName",
    "CFBundleExecutable",
    "CFBundleShortVersionString",
    "CFBundleVersion",
    "CFBundlePackageType",
)

MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
MH_MAGIC = 0xFEEDFACE
MH_CIGAM = 0xCEFAEDFE
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA

MH_EXECUTE = 0x2
LC_CODE_SIGNATURE = 0x1D
LC_BUILD_VERSION = 0x32

PLATFORM_IOS = 2
PLATFORM_MACOS = 1
PLATFORM_IOSSIMULATOR = 7

CPU_TYPE_X86_64 = 0x01000007

PLATFORM_NAMES = {PLATFORM_MACOS: "macOS", PLATFORM_IOS: "iOS", PLATFORM_IOSSIMULATOR: "iOS Simulator"}


class Severity(str, Enum):
    ERROR = "error"
    WARNING = "warning"
    INFO = "info"


@dataclass
class Finding:
    code: str
    severity: Severity
    message: str

    def to_dict(self) -> Dict[str, str]:
        return {"code": self.code, "severity": self.severity.value, "message": self.message}


@dataclass
class Report:
    path: str
    findings: List[Finding] = field(default_factory=list)

    def error(self, code: str, message: str) -> None:
        self.findings.append(Finding(code, Severity.ERROR, message))

    def warning(self, code: str, message: str) -> None:
        self.findings.append(Finding(code, Severity.WARNING, message))

    def info(self, code: str, message: str) -> None:
        self.findings.append(Finding(code, Severity.INFO, message))

    @property
    def passed(self) -> bool:
        return not any(f.severity == Severity.ERROR for f in self.findings)

    def to_dict(self) -> Dict[str, object]:
        return {
            "path": self.path,
            "passed": self.passed,
            "findings": [f.to_dict() for f in self.findings],
        }


class BundleSource(Protocol):
    """Uniform read access over an archive or a directory tree."""

    is_directory: bool

    def names(self) -> List[str]: ...

    def read(self, name: str) -> bytes: ...

    def extract(self, destination: Path) -> Path: ...


class ZipSource:
    """Bundle source backed by a ``.ipa`` or ``.zip`` archive."""

    is_directory = False

    def __init__(self, archive_path: Path) -> None:
        self.archive_path = archive_path
        try:
            self._zip = zipfile.ZipFile(archive_path)
        except (zipfile.BadZipFile, OSError) as exc:
            raise ValueError(f"unreadable archive: {exc}") from exc

    def names(self) -> List[str]:
        return [info.filename for info in self._zip.infolist() if not info.is_dir()]

    def read(self, name: str) -> bytes:
        return self._zip.read(name)

    def extract(self, destination: Path) -> Path:
        self._zip.extractall(destination)
        return destination

    def close(self) -> None:
        self._zip.close()


class DirectorySource:
    """Bundle source backed by an unpacked ``.app`` directory."""

    is_directory = True

    def __init__(self, root: Path) -> None:
        self.root = root

    def _relative(self) -> List[str]:
        return [
            str(path.relative_to(self.root))
            for path in self.root.rglob("*")
            if path.is_file()
        ]

    def names(self) -> List[str]:
        return [name.replace(os.sep, "/") for name in self._relative()]

    def read(self, name: str) -> bytes:
        return (self.root / Path(*PurePosixPath(name).parts)).read_bytes()

    def extract(self, destination: Path) -> Path:
        target = destination / self.root.name
        shutil.copytree(self.root, target, symlinks=True)
        return target


@dataclass
class SliceInfo:
    cputype: int
    platform: Optional[int]
    minimum_os: Optional[str]
    signed: bool
    filetype: Optional[int] = None


def parse_macho(data: bytes) -> List[SliceInfo]:
    """Parse a Mach-O image (thin or universal) into per-slice information."""
    if len(data) < 8:
        raise ValueError("truncated Mach-O header")

    magic_be = struct.unpack(">I", data[:4])[0]
    slices: List[SliceInfo] = []

    if magic_be in (FAT_MAGIC, FAT_CIGAM):
        endian = ">" if magic_be == FAT_MAGIC else "<"
        count = struct.unpack(f"{endian}I", data[4:8])[0]
        offset = 8
        for _ in range(count):
            if offset + 20 > len(data):
                raise ValueError("truncated universal header")
            cputype, _, slice_offset, slice_size, _ = struct.unpack(
                f"{endian}IIIII", data[offset : offset + 20]
            )
            slices.append(
                _parse_thin(data[slice_offset : slice_offset + slice_size], cputype)
            )
            offset += 20
        return slices

    slices.append(_parse_thin(data, None))
    return slices


def _parse_thin(data: bytes, inherited_cputype: Optional[int]) -> SliceInfo:
    if len(data) < 32:
        raise ValueError("truncated Mach-O slice")
    magic = struct.unpack("<I", data[:4])[0]
    if magic in (MH_MAGIC_64, MH_MAGIC):
        endian = "<"
    elif magic in (MH_CIGAM_64, MH_CIGAM):
        endian = ">"
    else:
        raise ValueError("not a Mach-O image")

    is_64 = magic in (MH_MAGIC_64, MH_CIGAM_64)
    header_size = 32 if is_64 else 28
    if len(data) < header_size:
        raise ValueError("truncated Mach-O header")

    fields = struct.unpack(f"{endian}IiiIIII", data[:28])
    cputype = fields[1] if inherited_cputype is None else inherited_cputype
    filetype = fields[3]
    ncmds = fields[4]
    sizeofcmds = fields[5]

    signed = False
    platform: Optional[int] = None
    minimum_os: Optional[str] = None

    offset = header_size
    end = min(len(data), header_size + sizeofcmds)
    for _ in range(ncmds):
        if offset + 8 > end:
            break
        cmd, cmdsize = struct.unpack(f"{endian}II", data[offset : offset + 8])
        if cmdsize < 8 or offset + cmdsize > len(data):
            break
        if cmd == LC_CODE_SIGNATURE:
            if cmdsize >= 16:
                _, _, dataoff, datasize = struct.unpack(f"{endian}IIII", data[offset : offset + 16])
                signed = datasize > 0 and dataoff + datasize <= len(data)
            else:
                signed = True
        elif cmd == LC_BUILD_VERSION and cmdsize >= 24:
            platform_raw, minos, _, _ = struct.unpack(f"{endian}IIII", data[offset + 8 : offset + 24])
            platform = platform_raw
            minimum_os = _packed_version(minos)
        offset += cmdsize

    return SliceInfo(
        cputype=cputype,
        platform=platform,
        minimum_os=minimum_os,
        signed=signed,
        filetype=filetype,
    )


def _packed_version(value: int) -> str:
    major = (value >> 16) & 0xFFFF
    minor = (value >> 8) & 0xFF
    patch = value & 0xFF
    return f"{major}.{minor}.{patch}"


def compare_versions(left: str, right: str) -> int:
    def key(version: str) -> List[int]:
        parts = re.findall(r"\d+", version)
        return [int(p) for p in parts] or [0]

    a, b = key(left), key(right)
    length = max(len(a), len(b))
    a += [0] * (length - len(a))
    b += [0] * (length - len(b))
    return (a > b) - (a < b)


def version_core(version: str) -> str:
    """Return the numeric MAJOR.MINOR.PATCH prefix of a release version."""
    match = re.match(r"^(\d+\.\d+\.\d+)", version.strip())
    return match.group(1) if match else version.strip()


def version_channel(version: str) -> Optional[str]:
    """Return the prerelease channel encoded in a release version."""
    match = re.match(r"^\d+\.\d+\.\d+-([0-9A-Za-z]+)", version.strip())
    return match.group(1).lower() if match else None


class BundleValidator:
    """Runs every check against one bundle source and records findings."""

    def __init__(
        self,
        report: Report,
        source: BundleSource,
        *,
        bundle_id: str,
        expected_version: Optional[str],
        build_number: Optional[str],
        platform: str,
        min_os: Optional[str],
        allow_missing_provisioning: bool,
        allow_development_profile: bool,
        allow_simulator: bool,
        verify_signature: bool,
        allow_unsigned: bool = False,
    ) -> None:
        self.report = report
        self.source = source
        self.bundle_id = bundle_id
        self.expected_version = expected_version
        self.build_number = build_number
        self.platform = platform
        self.min_os = min_os
        self.allow_missing_provisioning = allow_missing_provisioning
        self.allow_development_profile = allow_development_profile
        self.allow_simulator = allow_simulator
        self.verify_signature = verify_signature
        self.allow_unsigned = allow_unsigned

    # -- helpers -----------------------------------------------------------

    def _run(self, command: Sequence[str], cwd: Optional[Path] = None) -> Optional[str]:
        try:
            completed = subprocess.run(
                list(command),
                cwd=str(cwd) if cwd else None,
                check=False,
                capture_output=True,
                text=True,
            )
        except (OSError, subprocess.SubprocessError):
            return None
        if completed.returncode != 0:
            return None
        # Signing tools report metadata on standard error; merge both streams.
        return f"{completed.stdout}\n{completed.stderr}"

    def _normalize(self, names: Sequence[str]) -> List[str]:
        return [name.replace(os.sep, "/") for name in names]

    # -- checks ------------------------------------------------------------

    def locate_bundle(self) -> Optional[str]:
        """Return the source-relative prefix of the single ``.app`` bundle."""
        names = self._normalize(self.source.names())
        if not names:
            self.report.error("archive.empty", "the input contains no files")
            return None

        if isinstance(self.source, DirectorySource):
            if not self.source.root.name.endswith(".app"):
                self.report.warning("bundle.name", f"directory {self.source.root.name!r} is not an .app bundle")
            return ""

        roots = {name.split("/", 1)[0] for name in names}
        unexpected = sorted(
            root
            for root in roots - ALLOWED_ARCHIVE_ROOTS
            if not root.endswith(".app")
        )
        if unexpected:
            self.report.error("archive.unexpected_root", f"unexpected top-level entries: {', '.join(unexpected)}")

        residue = [name for name in names if "__MACOSX" in name.split("/") or name.rsplit("/", 1)[-1].startswith("._")]
        if residue:
            self.report.error("archive.resource_fork_residue", f"{len(residue)} resource-fork entries present")

        bundles = sorted({name.split("/")[1] for name in names if name.startswith("Payload/") and name.count("/") >= 2 and name.split("/")[1].endswith(".app")})
        if not bundles:
            bundles = sorted({name.split("/")[0] for name in names if name.count("/") >= 1 and name.split("/")[0].endswith(".app")})
        if not bundles:
            self.report.error("bundle.missing", "no Payload/<Name>.app bundle found")
            return None
        if len(bundles) > 1:
            self.report.error("bundle.multiple", f"expected exactly one application bundle, found {len(bundles)}: {', '.join(bundles)}")
            return None

        bundle = bundles[0]
        prefix = f"Payload/{bundle}/" if any(name.startswith(f"Payload/{bundle}/") for name in names) else f"{bundle}/"
        if not bundle[:-4] == APP_NAME:
            self.report.warning("bundle.name", f"bundle is named {bundle!r}; expected {APP_NAME + '.app'!r}")
        return prefix

    def check_info_plist(self, prefix: str) -> Optional[Dict[str, object]]:
        plist_path = f"{prefix}Info.plist"
        try:
            raw = self.source.read(plist_path)
        except (KeyError, FileNotFoundError, OSError):
            self.report.error("plist.missing", f"{plist_path} not found")
            return None
        try:
            info = plistlib.loads(raw)
        except plistlib.InvalidFileException as exc:
            self.report.error("plist.invalid", f"{plist_path} is not a valid property list: {exc}")
            return None
        if not isinstance(info, dict):
            self.report.error("plist.invalid", f"{plist_path} root is not a dictionary")
            return None

        minimum_key = "MinimumOSVersion" if self.platform == "iOS" else "LSMinimumSystemVersion"
        required_keys = REQUIRED_INFO_KEYS + (minimum_key,)
        missing = [key for key in required_keys if key not in info]
        if missing:
            self.report.error("plist.missing_keys", f"missing required keys: {', '.join(missing)}")

        identifier = str(info.get("CFBundleIdentifier", ""))
        if identifier != self.bundle_id:
            self.report.error("identity.bundle_identifier", f"CFBundleIdentifier is {identifier!r}; expected {self.bundle_id!r}")
        else:
            self.report.info("identity.bundle_identifier", f"bundle identifier {identifier}")

        short_version = str(info.get("CFBundleShortVersionString", ""))
        if self.expected_version is not None:
            expected_core = version_core(self.expected_version)
            if short_version != self.expected_version and short_version != expected_core:
                self.report.error(
                    "version.mismatch",
                    f"CFBundleShortVersionString is {short_version!r}; expected {expected_core!r}",
                )
            else:
                self.report.info("version.short", f"marketing version {short_version}")
            expected_channel = version_channel(self.expected_version)
            declared_channel = str(info.get("IyanZignReleaseChannel", "")).strip().lower()
            if expected_channel and declared_channel and declared_channel != expected_channel:
                self.report.error(
                    "version.channel_mismatch",
                    f"IyanZignReleaseChannel is {declared_channel!r}; expected {expected_channel!r}",
                )
            elif expected_channel:
                self.report.info("version.channel", f"release channel {expected_channel}")
        else:
            self.report.info("version.short", f"marketing version {short_version}")

        build = str(info.get("CFBundleVersion", ""))
        if not build.isdigit():
            self.report.error("version.build_not_numeric", f"CFBundleVersion {build!r} is not numeric")
        elif self.build_number is not None and build != self.build_number:
            self.report.error("version.build_mismatch", f"CFBundleVersion is {build!r}; expected {self.build_number!r}")
        else:
            self.report.info("version.build", f"build number {build}")

        if info.get("CFBundlePackageType") != "APPL":
            self.report.warning("plist.package_type", f"CFBundlePackageType is {info.get('CFBundlePackageType')!r}; expected 'APPL'")

        minimum_os = info.get(minimum_key)
        if self.min_os and isinstance(minimum_os, str) and compare_versions(minimum_os, self.min_os) < 0:
            self.report.error(
                "platform.minimum_os",
                f"{minimum_key} {minimum_os} is below the required {self.min_os}",
            )

        return info

    def check_executable(self, prefix: str, info: Dict[str, object]) -> None:
        executable = info.get("CFBundleExecutable")
        if not isinstance(executable, str) or not executable:
            self.report.error("executable.missing_key", "CFBundleExecutable is absent")
            return
        if prefix.endswith("Contents/"):
            executable_path = f"{prefix}MacOS/{executable}"
        else:
            executable_path = f"{prefix}{executable}"
        try:
            data = self.source.read(executable_path)
        except (KeyError, FileNotFoundError, OSError):
            self.report.error("executable.missing", f"{executable_path} not found")
            return

        try:
            slices = parse_macho(data)
        except ValueError as exc:
            self.report.error("executable.not_macho", f"{executable_path}: {exc}")
            return

        if not slices:
            self.report.error("executable.no_slices", f"{executable_path} contains no architecture slices")
            return

        expected_platform = PLATFORM_MACOS if self.platform == "macOS" else PLATFORM_IOS
        for index, image_slice in enumerate(slices):
            label = f"slice {index} ({PLATFORM_NAMES.get(image_slice.platform, 'unknown platform')})"
            if image_slice.filetype != MH_EXECUTE:
                self.report.error("executable.filetype", f"{label} is not an executable image")
            if not image_slice.signed:
                if self.allow_unsigned:
                    self.report.warning("signature.load_command", f"{label} is unsigned (sideload-ready)")
                else:
                    self.report.error("signature.load_command", f"{label} has no code signature load command")
            if image_slice.platform is None:
                self.report.warning("platform.unknown", f"{label} carries no build-version load command")
                continue
            if image_slice.platform == PLATFORM_IOSSIMULATOR:
                if self.allow_simulator:
                    self.report.warning("platform.simulator", f"{label} targets the simulator")
                else:
                    self.report.error("platform.simulator", f"{label} targets the simulator; device export required")
            elif image_slice.platform != expected_platform:
                self.report.error("platform.mismatch", f"{label} targets {PLATFORM_NAMES.get(image_slice.platform)}; expected {self.platform}")
            if image_slice.cputype == CPU_TYPE_X86_64 and self.platform == "iOS":
                self.report.warning("platform.x86_64", f"{label} is an x86_64 slice")
            if self.min_os and image_slice.minimum_os and compare_versions(image_slice.minimum_os, self.min_os) < 0:
                self.report.error("platform.minimum_os", f"{label} requires {image_slice.minimum_os}; expected at least {self.min_os}")
            self.report.info("platform.slice", f"{label}: minimum OS {image_slice.minimum_os or 'unspecified'}")

    def check_provisioning(self, prefix: str) -> None:
        profile_path = f"{prefix}embedded.mobileprovision"
        names = set(self._normalize(self.source.names()))
        if profile_path not in names:
            if self.allow_missing_provisioning:
                self.report.warning("provisioning.missing", "no embedded provisioning profile (allowed)")
            elif self.allow_unsigned:
                self.report.warning("provisioning.missing", "no embedded provisioning profile (unsigned sideload-ready package)")
            else:
                self.report.error("provisioning.missing", f"{profile_path} not found")
            return

        data = self.source.read(profile_path)
        profile = self._decode_profile(data)
        if profile is None:
            self.report.error("provisioning.unreadable", "provisioning profile could not be decoded")
            return

        entitlements = profile.get("Entitlements", {}) if isinstance(profile, dict) else {}
        app_identifier = str(entitlements.get("application-identifier", ""))
        if app_identifier:
            suffix = app_identifier.split(".", 1)[1] if "." in app_identifier else app_identifier
            if suffix != self.bundle_id and not suffix.startswith(f"{self.bundle_id}."):
                self.report.error("provisioning.identifier_mismatch", f"profile application-identifier {app_identifier!r} does not match {self.bundle_id!r}")
            else:
                self.report.info("provisioning.identifier", f"profile application-identifier {app_identifier}")
        else:
            self.report.warning("provisioning.identifier_missing", "profile has no application-identifier entitlement")

        expiration = profile.get("ExpirationDate") if isinstance(profile, dict) else None
        if isinstance(expiration, datetime):
            if expiration.tzinfo is None:
                expiration = expiration.replace(tzinfo=timezone.utc)
            if expiration <= datetime.now(timezone.utc):
                self.report.error("provisioning.expired", f"profile expired on {expiration.date().isoformat()}")
            else:
                self.report.info("provisioning.expiry", f"profile expires on {expiration.date().isoformat()}")

        is_development = bool(profile.get("ProvisionedDevices")) if isinstance(profile, dict) else False
        get_task_allow = bool(entitlements.get("get-task-allow")) if isinstance(entitlements, dict) else False
        if is_development or get_task_allow:
            if self.allow_development_profile:
                self.report.warning("provisioning.development", "development provisioning profile (allowed)")
            else:
                self.report.error("provisioning.development", "development provisioning profile is not acceptable for distribution")

    def check_entitlements(self, prefix: str) -> None:
        """Validate any entitlement declaration bundled with the application."""
        names = set(self._normalize(self.source.names()))
        candidates = [
            f"{prefix}Entitlements.plist",
            f"{prefix}archived-expanded-entitlements.xcent",
        ]
        candidates.extend(
            sorted(
                name
                for name in names
                if name.startswith(prefix) and name.endswith(".xcent") and name not in candidates
            )
        )
        found = False
        for path in candidates:
            if path not in names:
                continue
            found = True
            try:
                raw = self.source.read(path)
            except (KeyError, FileNotFoundError, OSError) as exc:
                self.report.warning("entitlements.unreadable", f"{path}: {exc}")
                continue
            try:
                entitlements = plistlib.loads(raw)
            except (plistlib.InvalidFileException, ValueError):
                self.report.warning("entitlements.unreadable", f"{path} is not a property list")
                continue
            if not isinstance(entitlements, dict):
                self.report.warning("entitlements.invalid", f"{path} root is not a dictionary")
                continue
            identifier = entitlements.get("application-identifier") or entitlements.get(
                "com.apple.application-identifier"
            )
            if not identifier:
                self.report.info("entitlements.identifier_missing", f"{path} has no application identifier")
                continue
            suffix = str(identifier).split(".", 1)[1] if "." in str(identifier) else str(identifier)
            if suffix != self.bundle_id and not suffix.startswith(f"{self.bundle_id}."):
                self.report.error(
                    "entitlements.identifier_mismatch",
                    f"{path} application identifier {identifier!r} does not match {self.bundle_id!r}",
                )
            else:
                self.report.info("entitlements.identifier", f"{path} application identifier {identifier}")
        if not found:
            if self.allow_unsigned:
                self.report.info(
                    "entitlements.unsigned",
                    "unsigned package carries no entitlement declaration; entitlements are applied at sideload time",
                )
            else:
                self.report.info("entitlements.absent", "no separate entitlement declaration found")

    def _decode_profile(self, data: bytes) -> Optional[Dict[str, object]]:
        """Decode a CMS-wrapped provisioning profile into its property list."""
        security = shutil.which("security")
        if security:
            with tempfile.NamedTemporaryFile(suffix=".mobileprovision", delete=False) as handle:
                handle.write(data)
                temporary = handle.name
            try:
                output = self._run([security, "cms", "-D", "-i", temporary])
            finally:
                os.unlink(temporary)
            if output:
                try:
                    decoded = plistlib.loads(output.encode("utf-8"))
                    if isinstance(decoded, dict):
                        return decoded
                except plistlib.InvalidFileException:
                    pass

        start = data.find(b"<?xml")
        end = data.find(b"</plist>", start if start >= 0 else 0)
        if start < 0 or end < 0:
            return None
        try:
            decoded = plistlib.loads(data[start : end + len(b"</plist>")])
        except plistlib.InvalidFileException:
            return None
        return decoded if isinstance(decoded, dict) else None

    def check_signature(self, extracted: Path, prefix: str) -> None:
        if not self.verify_signature:
            return
        codesign = shutil.which("codesign")
        if not codesign:
            self.report.warning("signature.tool_unavailable", "codesign is unavailable; signature verification skipped")
            return
        bundle_dir = extracted / prefix.rstrip("/")
        if not bundle_dir.is_dir():
            self.report.warning("signature.bundle_missing", f"{bundle_dir} was not extracted; signature verification skipped")
            return
        try:
            completed = subprocess.run(
                [codesign, "--verify", "--deep", "--strict", "--verbose=2", str(bundle_dir)],
                capture_output=True,
                text=True,
                check=False,
            )
        except (OSError, subprocess.SubprocessError) as exc:
            self.report.warning("signature.tool_error", f"codesign could not run: {exc}")
            return
        if completed.returncode != 0:
            detail = (completed.stderr or completed.stdout).strip().splitlines()
            message = detail[-1] if detail else "signature invalid"
            self.report.error("signature.invalid", message)
            return
        details = self._run([codesign, "-dv", "--verbose=2", str(bundle_dir)])
        identifier_match = re.search(r"^Identifier=(.+)$", details or "", re.MULTILINE)
        team_match = re.search(r"^TeamIdentifier=(.+)$", details or "", re.MULTILINE)
        authority_match = re.search(r"^Authority=(.+)$", details or "", re.MULTILINE)
        self.report.info(
            "signature.valid",
            "signature valid"
            + (f" for {identifier_match.group(1)}" if identifier_match else "")
            + (f" (team {team_match.group(1)})" if team_match and team_match.group(1) != "not set" else "")
            + (f" issued by {authority_match.group(1)}" if authority_match else ""),
        )

    # -- entry point -------------------------------------------------------

    def run(self) -> None:
        bundle_prefix = self.locate_bundle()
        if bundle_prefix is None:
            return
        names = set(self._normalize(self.source.names()))
        content_prefix = bundle_prefix
        if (
            f"{bundle_prefix}Contents/Info.plist" in names
            and f"{bundle_prefix}Info.plist" not in names
        ):
            content_prefix = f"{bundle_prefix}Contents/"
        info = self.check_info_plist(content_prefix)
        if info is not None:
            self.check_executable(content_prefix, info)
        self.check_provisioning(content_prefix)
        self.check_entitlements(content_prefix)

        if self.verify_signature and not self.allow_unsigned:
            with tempfile.TemporaryDirectory(prefix="iyanzign-validate-") as temporary:
                destination = Path(temporary)
                try:
                    extracted = self.source.extract(destination)
                except (OSError, zipfile.BadZipFile) as exc:
                    self.report.warning("signature.extract_failed", f"bundle could not be extracted: {exc}")
                    return
                self.check_signature(extracted, bundle_prefix)


def load_expected_version(path: Optional[Path]) -> Optional[str]:
    if path is None:
        return None
    try:
        return path.read_text(encoding="utf-8").strip() or None
    except OSError:
        return None


def print_report(report: Report, as_json: bool, quiet: bool) -> None:
    if as_json:
        print(json.dumps(report.to_dict(), indent=2, sort_keys=True))
        return
    status = "PASS" if report.passed else "FAIL"
    print(f"[{status}] {report.path}")
    for finding in report.findings:
        if quiet and finding.severity == Severity.INFO:
            continue
        marker = {"error": "x", "warning": "!", "info": "i"}[finding.severity.value]
        print(f"  {marker} {finding.severity.value:>7} {finding.code}: {finding.message}")


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="validate_ipa.py",
        description="Validate an exported IyanZign package against repository policy.",
    )
    parser.add_argument("paths", nargs="+", type=Path, help=".ipa, .zip, or .app bundle paths to validate")
    parser.add_argument("--bundle-id", default=DEFAULT_BUNDLE_ID, help=f"Expected bundle identifier (default: {DEFAULT_BUNDLE_ID})")
    parser.add_argument("--version-file", type=Path, default=None, help="File holding the expected marketing version (default: Config/VERSION when present)")
    parser.add_argument("--expected-version", default=None, help="Expected CFBundleShortVersionString; overrides --version-file")
    parser.add_argument("--build-number", default=None, help="Expected numeric CFBundleVersion")
    parser.add_argument("--platform", choices=("iOS", "macOS"), default="iOS", help="Target platform of the export (default: iOS)")
    parser.add_argument("--min-os", default=None, help="Minimum OS version the export must support, for example 17.0")
    parser.add_argument("--allow-missing-provisioning", action="store_true", help="Tolerate bundles without embedded.mobileprovision")
    parser.add_argument("--allow-development-profile", action="store_true", help="Tolerate development provisioning profiles")
    parser.add_argument("--allow-simulator", action="store_true", help="Tolerate simulator platform slices")
    parser.add_argument(
        "--allow-unsigned",
        action="store_true",
        help="Accept an unsigned sideload-ready package with no embedded provisioning profile",
    )
    parser.add_argument("--no-verify-signature", dest="verify_signature", action="store_false", help="Skip codesign verification")
    parser.add_argument("--json", action="store_true", help="Emit a JSON report")
    parser.add_argument("--quiet", action="store_true", help="Hide informational findings")
    return parser.parse_args(argv)


def open_source(path: Path) -> BundleSource:
    if path.is_dir():
        return DirectorySource(path)
    if path.is_file():
        return ZipSource(path)
    raise FileNotFoundError(f"{path} does not exist")


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    expected_version = args.expected_version or load_expected_version(args.version_file or Path("Config/VERSION"))

    reports: List[Report] = []
    for path in args.paths:
        report = Report(str(path))
        reports.append(report)
        try:
            source = open_source(path)
        except (FileNotFoundError, ValueError) as exc:
            report.error("input.unreadable", str(exc))
            continue
        try:
            validator = BundleValidator(
                report,
                source,
                bundle_id=args.bundle_id,
                expected_version=expected_version,
                build_number=args.build_number,
                platform=args.platform,
                min_os=args.min_os,
                allow_missing_provisioning=args.allow_missing_provisioning,
                allow_development_profile=args.allow_development_profile,
                allow_simulator=args.allow_simulator,
                verify_signature=args.verify_signature,
                allow_unsigned=args.allow_unsigned,
            )
            validator.run()
        finally:
            if isinstance(source, ZipSource):
                source.close()

    for report in reports:
        print_report(report, args.json, args.quiet)

    return 0 if all(report.passed for report in reports) else 1


if __name__ == "__main__":
    sys.exit(main())
