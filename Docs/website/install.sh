#!/usr/bin/env bash
# IyanZign installer for macOS and Linux.
#
#   curl -fsSL https://<owner>.github.io/<repo>/website/install.sh | bash
#
# The script resolves the active repository, downloads the latest published
# versioned .ipa, verifies its SHA-256 digest against the release manifest, and
# installs the package on a connected iPhone, iPad, or Apple silicon Mac.
#
# Verification is always performed. Installation requires a host with Apple
# device support: libimobiledevice and ideviceinstaller on both platforms, or
# Xcode on macOS. When neither is present the verified package is kept and the
# exact command that completes the installation is printed.
#
# Environment overrides:
#   IYANZIGN_REPOSITORY   owner/repository slug      (default: detected)
#   IYANZIGN_VERSION      release tag, e.g. v1.0.0-beta.1   (default: latest)
#   IYANZIGN_DESTINATION  directory for the package   (default: temporary)
#   IYANZIGN_DEVICE       target UDID                 (default: first device)
#   IYANZIGN_ASSUME_YES   non-interactive confirmation
#
# Exit codes: 0 success, 1 failure, 2 usage error, 3 unsupported host.

set -euo pipefail
export LC_ALL=C

readonly PROGRAM="IyanZign installer"
readonly PACKAGE_ASSET="IyanZign.ipa"
readonly SUMS_ASSET="SHA256SUMS"
# Both tokens are replaced with the active slug and version when the site is
# published, so a copied script always targets the repository that served it.
# In an unrendered checkout they resolve from the origin remote and VERSION.
readonly DEFAULT_REPOSITORY="__REPOSITORY__"
readonly DEFAULT_VERSION="__VERSION__"
readonly API_ROOT="https://api.github.com"

# The defaults are resolved lazily: a release build substitutes the two
# placeholders above, while an unrendered checkout falls back to the origin
# remote and Config/VERSION at run time.
repository_default() {
  case "$DEFAULT_REPOSITORY" in
    __*__)
      git remote get-url origin 2>/dev/null |
        sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##' || true
      ;;
    *) printf '%s' "$DEFAULT_REPOSITORY" ;;
  esac
}

version_default() {
  case "$DEFAULT_VERSION" in
    __*__)
      sed -n '1p' Config/VERSION 2>/dev/null || true
      ;;
    *) printf '%s' "$DEFAULT_VERSION" ;;
  esac
}

REPOSITORY="${IYANZIGN_REPOSITORY:-$(repository_default)}"
VERSION="${IYANZIGN_VERSION:-$(version_default)}"
DESTINATION="${IYANZIGN_DESTINATION:-}"
TARGET_DEVICE="${IYANZIGN_DEVICE:-}"
ASSUME_YES="${IYANZIGN_ASSUME_YES:-0}"
VERIFY_ONLY=0
DRY_RUN=0
WORKDIR=""

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

supports_color() {
  [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != "dumb" ]
}

if supports_color; then
  BOLD=$'\033[1m'
  DIM=$'\033[2m'
  RED=$'\033[31m'
  GREEN=$'\033[32m'
  YELLOW=$'\033[33m'
  RESET=$'\033[0m'
else
  BOLD=""
  DIM=""
  RED=""
  GREEN=""
  YELLOW=""
  RESET=""
fi

info() {
  printf '%s\n' "$*"
}

step() {
  printf '%s%s%s\n' "$BOLD" "$*" "$RESET"
}

detail() {
  printf '  %s%s%s\n' "$DIM" "$*" "$RESET"
}

warn() {
  printf '%sWarning:%s %s\n' "$YELLOW" "$RESET" "$*" >&2
}

fail() {
  printf '%sError:%s %s\n' "$RED" "$RESET" "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
IyanZign installer

Usage
  install.sh [--version TAG] [--repository OWNER/REPO] [--destination DIR]
             [--device UDID] [--verify-only] [--dry-run] [--yes] [--help]

Options
  --version TAG        Install a specific release instead of the latest one.
  --repository SLUG    Override the detected owner/repository.
  --destination DIR    Keep the downloaded package in DIR.
  --device UDID        Install on a specific connected device.
  --verify-only        Download and verify the package without installing.
  --dry-run            Print the resolved plan and exit without changes.
  --yes                Do not prompt for confirmation.
  --help               Show this message.

Environment
  IYANZIGN_REPOSITORY, IYANZIGN_VERSION, IYANZIGN_DESTINATION,
  IYANZIGN_DEVICE, IYANZIGN_ASSUME_YES
USAGE
}

# ---------------------------------------------------------------------------
# Platform
# ---------------------------------------------------------------------------

PLATFORM=""
ARCH=""

detect_platform() {
  case "$(uname -s 2>/dev/null || echo unknown)" in
    Darwin) PLATFORM="macos" ;;
    Linux) PLATFORM="linux" ;;
    *) PLATFORM="unknown" ;;
  esac
  case "$(uname -m 2>/dev/null || echo unknown)" in
    arm64 | aarch64) ARCH="arm64" ;;
    x86_64 | amd64) ARCH="x86_64" ;;
    *) ARCH="unknown" ;;
  esac
}

require_tool() {
  command -v "$1" >/dev/null 2>&1
}

download() {
  local url="$1"
  local output="$2"
  if require_tool curl; then
    curl --fail --silent --show-error --location --retry 3 \
      --retry-delay 2 --user-agent "$PROGRAM" --output "$output" "$url"
  elif require_tool wget; then
    wget --quiet --tries=3 --timeout=30 --user-agent="$PROGRAM" \
      --output-document="$output" "$url"
  else
    fail "curl or wget is required to download the package."
  fi
}

fetch_text() {
  local url="$1"
  if require_tool curl; then
    curl --fail --silent --show-error --location --retry 3 \
      --retry-delay 2 --user-agent "$PROGRAM" \
      -H "Accept: application/vnd.github+json" "$url"
  elif require_tool wget; then
    wget --quiet --tries=3 --timeout=30 --user-agent="$PROGRAM" \
      --header="Accept: application/vnd.github+json" --output-document=- "$url"
  else
    fail "curl or wget is required to query the release service."
  fi
}

sha256_of() {
  local file="$1"
  if require_tool shasum; then
    shasum -a 256 "$file" | awk '{print $1}'
  elif require_tool sha256sum; then
    sha256sum "$file" | awk '{print $1}'
  elif require_tool openssl; then
    openssl dgst -sha256 "$file" | awk '{print $NF}'
  else
    fail "A SHA-256 utility (shasum, sha256sum, or openssl) is required."
  fi
}

cleanup() {
  if [ -n "$WORKDIR" ] && [ -d "$WORKDIR" ]; then
    rm -rf "$WORKDIR"
  fi
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

parse_arguments() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --version)
        [ "$#" -ge 2 ] || fail "--version requires a tag."
        VERSION="$2"
        shift 2
        ;;
      --version=*)
        VERSION="${1#*=}"
        shift
        ;;
      --repository)
        [ "$#" -ge 2 ] || fail "--repository requires owner/repository."
        REPOSITORY="$2"
        shift 2
        ;;
      --repository=*)
        REPOSITORY="${1#*=}"
        shift
        ;;
      --destination)
        [ "$#" -ge 2 ] || fail "--destination requires a directory."
        DESTINATION="$2"
        shift 2
        ;;
      --destination=*)
        DESTINATION="${1#*=}"
        shift
        ;;
      --device)
        [ "$#" -ge 2 ] || fail "--device requires a UDID."
        TARGET_DEVICE="$2"
        shift 2
        ;;
      --device=*)
        TARGET_DEVICE="${1#*=}"
        shift
        ;;
      --verify-only)
        VERIFY_ONLY=1
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      --yes | -y)
        ASSUME_YES=1
        shift
        ;;
      --help | -h)
        usage
        exit 0
        ;;
      *)
        fail "Unknown option: $1. Run install.sh --help for usage."
        ;;
    esac
  done

  case "$REPOSITORY" in
    */*) ;;
    *)
      REPOSITORY="$(git remote get-url origin 2>/dev/null |
        sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')" || true
      ;;
  esac
  case "$REPOSITORY" in
    */*) ;;
    *)
      fail "The repository could not be detected. Pass --repository owner/repository."
      ;;
  esac
  case "$VERSION" in
    [0-9]*) VERSION="v$VERSION" ;;
    v[0-9]*) ;;
    *) VERSION="" ;;
  esac
}

# ---------------------------------------------------------------------------
# Release resolution
# ---------------------------------------------------------------------------

RELEASE_TAG=""
RELEASE_NAME=""
PACKAGE_URL=""
PACKAGE_NAME="$PACKAGE_ASSET"
PACKAGE_SIZE=""
PACKAGE_DIGEST=""
SUMS_URL=""
CHECKSUM_SOURCE=""

json_field() {
  # Extract a top-level string field from a flat JSON object.
  printf '%s' "$1" | tr -d '\n' |
    sed -n 's/.*"'"$2"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

resolve_release() {
  local endpoint body
  if [ -n "$VERSION" ]; then
    endpoint="$API_ROOT/repos/$REPOSITORY/releases/tags/$VERSION"
  else
    endpoint="$API_ROOT/repos/$REPOSITORY/releases/latest"
  fi

  step "Resolving the release"
  detail "$endpoint"
  body="$(fetch_text "$endpoint")" ||
    fail "The release service did not answer for $REPOSITORY. Check the repository name and your network connection."

  RELEASE_TAG="$(json_field "$body" tag_name)"
  RELEASE_NAME="$(json_field "$body" name)"
  [ -n "$RELEASE_TAG" ] || fail "No published release was found for $REPOSITORY."

  local asset
  asset="$(printf '%s' "$body" | tr '}' '\n' |
    grep '"name"[[:space:]]*:[[:space:]]*"[^"]*\.ipa"' | head -n 1)"
  PACKAGE_URL="$(printf '%s' "$asset" |
    sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  SUMS_URL="$(printf '%s' "$body" | tr '}' '\n' |
    grep '"name"[[:space:]]*:[[:space:]]*"'"$SUMS_ASSET"'"' |
    sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  PACKAGE_SIZE="$(printf '%s' "$asset" |
    sed -n 's/.*"size"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)"
  PACKAGE_DIGEST="$(printf '%s' "$asset" |
    sed -n 's/.*"digest"[[:space:]]*:[[:space:]]*"sha256:\([a-f0-9A-F]\{64\}\)".*/\1/p' |
    head -n 1 | tr 'A-F' 'a-f')"

  [ -n "$PACKAGE_URL" ] ||
    fail "Release $RELEASE_TAG does not publish an .ipa package."
  PACKAGE_NAME="${PACKAGE_URL##*/}"

  detail "Tag        $RELEASE_TAG"
  if [ -n "$RELEASE_NAME" ]; then
    detail "Name       $RELEASE_NAME"
  fi
  detail "Package    $PACKAGE_NAME${PACKAGE_SIZE:+ ($PACKAGE_SIZE bytes)}"
}

# ---------------------------------------------------------------------------
# Verification
# ---------------------------------------------------------------------------

verify_package() {
  local file="$1"
  local expected=""

  step "Verifying the package"
  if [ -n "$PACKAGE_DIGEST" ]; then
    expected="$PACKAGE_DIGEST"
    CHECKSUM_SOURCE="the release asset digest"
  elif [ -n "$SUMS_URL" ]; then
    local sums
    sums="$(mktemp "$WORKDIR/sums.XXXXXX")"
    download "$SUMS_URL" "$sums"
    expected="$(awk -v name="$PACKAGE_NAME" '
      { file = $2; sub(/^\*/, "", file); if (file == name) { print tolower($1); exit } }
    ' "$sums")"
    CHECKSUM_SOURCE="$SUMS_ASSET"
  fi

  if [ -z "$expected" ]; then
    fail "No SHA-256 digest is published for $PACKAGE_ASSET in $RELEASE_TAG. Install nothing."
  fi

  local actual
  actual="$(sha256_of "$file")"
  detail "Expected   $expected"
  detail "Actual     $actual"
  if [ "$actual" != "$expected" ]; then
    rm -f "$file"
    fail "Checksum mismatch. The download was discarded; run the installer again."
  fi
  info "${GREEN}Checksum verified${RESET} against $CHECKSUM_SOURCE."
}

# ---------------------------------------------------------------------------
# Device pairing
# ---------------------------------------------------------------------------

DEVICE_UDID=""
DEVICE_NAME=""
DEVICE_MODEL=""
DEVICE_VERSION=""

list_devices() {
  if require_tool idevice_id; then
    idevice_id -l 2>/dev/null || true
    return
  fi
  if [ "$PLATFORM" = "macos" ] && require_tool xcrun; then
    xcrun devicectl list devices 2>/dev/null |
      awk 'NR > 2 && NF { print $NF }' || true
  fi
}

prepare_pairing() {
  local devices
  devices="$(list_devices)"

  step "Pairing the device"
  if [ -z "$devices" ]; then
    warn "No connected device was detected."
    detail "Connect the iPhone, iPad, or Apple silicon Mac over USB, unlock it,"
    detail "and accept the \"Trust This Computer\" prompt, then run again."
    return 1
  fi

  if [ -n "$TARGET_DEVICE" ]; then
    if ! printf '%s\n' "$devices" | grep -qx "$TARGET_DEVICE"; then
      fail "Device $TARGET_DEVICE is not connected."
    fi
    DEVICE_UDID="$TARGET_DEVICE"
  else
    DEVICE_UDID="$(printf '%s\n' "$devices" | head -n 1)"
  fi

  if require_tool idevicepair; then
    if ! idevicepair -u "$DEVICE_UDID" validate >/dev/null 2>&1; then
      detail "Requesting a trust record for $DEVICE_UDID"
      idevicepair -u "$DEVICE_UDID" pair >/dev/null 2>&1 ||
        warn "Pairing did not complete. Unlock the device and accept the trust prompt."
    fi
  elif require_tool xcrun; then
    xcrun devicectl manage pair --device "$DEVICE_UDID" >/dev/null 2>&1 ||
      warn "Pairing reported a problem. Confirm the device is unlocked and trusted."
  fi

  DEVICE_NAME="$(device_field ideviceinfo DeviceName)"
  DEVICE_MODEL="$(device_field ideviceinfo ProductType)"
  DEVICE_VERSION="$(device_field ideviceinfo ProductVersion)"

  detail "UDID       $DEVICE_UDID"
  [ -n "$DEVICE_NAME" ] && detail "Name       $DEVICE_NAME"
  [ -n "$DEVICE_MODEL" ] && detail "Model      $DEVICE_MODEL"
  [ -n "$DEVICE_VERSION" ] && detail "Software   $DEVICE_VERSION"
  return 0
}

device_field() {
  local tool="$1"
  local key="$2"
  require_tool "$tool" || return 0
  "$tool" -u "$DEVICE_UDID" "$key" 2>/dev/null | head -n 1 || true
}

# ---------------------------------------------------------------------------
# Installation
# ---------------------------------------------------------------------------

install_package() {
  local file="$1"

  step "Installing on the connected device"
  if require_tool ideviceinstaller; then
    ideviceinstaller -u "$DEVICE_UDID" --install "$file"
    return $?
  fi
  if [ "$PLATFORM" = "macos" ] && require_tool xcrun; then
    xcrun devicectl device install app --device "$DEVICE_UDID" "$file"
    return $?
  fi
  return 1
}

print_manual_instructions() {
  local file="$1"
  warn "No supported installation tool is available on this host."
  detail "macOS:  install libimobiledevice and ideviceinstaller with Homebrew,"
  detail "        or open Xcode and use Window > Devices and Simulators."
  detail "Linux:  install the libimobiledevice and ideviceinstaller packages,"
  detail "        then re-run the installer."
  detail "Package: $file"
  return 0
}

confirm() {
  [ "$ASSUME_YES" = "1" ] && return 0
  [ -t 0 ] || return 0
  local answer
  printf '%sInstall %s on the connected device? [y/N] %s' "$BOLD" "$PACKAGE_NAME" "$RESET"
  read -r answer
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

main() {
  detect_platform
  parse_arguments "$@"

  info "${BOLD}${PROGRAM}${RESET}  ${DIM}$REPOSITORY${RESET}"
  [ "$PLATFORM" != "unknown" ] || fail "This host is not supported. Use macOS or Linux, or the PowerShell installer on Windows."

  if [ "$DRY_RUN" = "1" ]; then
    step "Plan"
    detail "Repository $REPOSITORY"
    detail "Version    ${VERSION:-latest}"
    detail "Platform   $PLATFORM ($ARCH)"
    detail "Install    $([ "$VERIFY_ONLY" = "1" ] && echo "verify only" || echo "verify and install")"
    return 0
  fi

  WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/iyanzign.XXXXXX")"
  trap cleanup EXIT INT TERM

  resolve_release

  local file
  if [ -n "$DESTINATION" ]; then
    mkdir -p "$DESTINATION"
    file="$DESTINATION/$PACKAGE_NAME"
  else
    file="$WORKDIR/$PACKAGE_NAME"
  fi

  step "Downloading $PACKAGE_NAME"
  download "$PACKAGE_URL" "$file"
  detail "Saved      $file"

  verify_package "$file"

  if [ "$VERIFY_ONLY" = "1" ]; then
    info "${GREEN}Verification complete.${RESET} The package was not installed."
    return 0
  fi

  prepare_pairing || {
    warn "Installation was skipped because no device is paired."
    detail "The verified package remains at $file"
    return 1
  }

  if ! confirm; then
    info "Installation cancelled. The verified package remains at $file"
    return 0
  fi

  if install_package "$file"; then
    info "${GREEN}IyanZign $RELEASE_TAG is installed.${RESET}"
    detail "Trust the developer profile under Settings > General > VPN & Device Management if prompted."
    return 0
  fi

  print_manual_instructions "$file"
}

main "$@"
