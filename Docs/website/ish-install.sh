#!/bin/sh
# IyanZign on-device installer for a local shell such as iSH.
#
#   apk add -U -q curl
#   curl -fsSLo iyanzign "https://iyanmahbub.github.io/IyanZign/website/ish-install.sh"
#   chmod +x iyanzign
#   ./iyanzign
#
# The script runs inside the shell environment on the device itself. It
# resolves the published release, downloads the exact versioned .ipa, verifies
# its SHA-256 digest against the published manifest, and stages the package for
# installation through the IyanZign deep link. When the deep link cannot be
# opened automatically, the verified file stays in place and the exact path is
# printed so the app can import it from the library.
#
# Verification is always performed before anything is handed to the device.
# The script never installs software from an unverified address and never
# writes outside its own working directory and the calling user's profile.
#
# Environment overrides:
#   IYANZIGN_REPOSITORY   owner/repository slug        (default: substituted)
#   IYANZIGN_VERSION      release tag                  (default: substituted)
#   IYANZIGN_SITE         site root for the deep link  (default: substituted)
#   IYANZIGN_DESTINATION  directory for the package    (default: ~/Documents/IyanZign)
#   IYANZIGN_NO_PROFILE   set to 1 to skip the shell profile hook
#
# Exit codes: 0 success, 1 failure, 2 usage error, 3 unsupported shell.

set -eu
export LC_ALL=C

readonly PROGRAM="IyanZign on-device installer"
readonly PACKAGE_ASSET="IyanZign.ipa"
readonly SUMS_ASSET="SHA256SUMS"
readonly API_ROOT="https://api.github.com"

# Both placeholders are replaced when the site is published. In an unrendered
# checkout the script falls back to the origin remote and Config/VERSION.
DEFAULT_REPOSITORY="__REPOSITORY__"
DEFAULT_VERSION="__VERSION__"
DEFAULT_SITE="__SITE_URL__"

PROFILE_MARKER="# IyanZign launcher"
PROFILE_BLOCK="~/iyanzign-launch.sh"

info() {
  printf '%s\n' "$*"
}

step() {
  printf '\n== %s ==\n' "$*"
}

detail() {
  printf '   %s\n' "$*"
}

warn() {
  printf 'Warning: %s\n' "$*" >&2
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
IyanZign on-device installer

Usage
  iyanzign [--version TAG] [--site URL] [--destination DIR]
            [--no-profile] [--verify-only] [--help]

Options
  --version TAG       Install a specific release instead of the latest one.
  --site URL          Base address used to open the deep link.
  --destination DIR   Keep the package in DIR instead of ~/Documents/IyanZign.
  --no-profile        Do not add the launcher hook to ~/.profile.
  --verify-only       Download and verify the package without staging it.
  --help              Show this message.

Environment
  IYANZIGN_REPOSITORY, IYANZIGN_VERSION, IYANZIGN_SITE,
  IYANZIGN_DESTINATION, IYANZIGN_NO_PROFILE
USAGE
}

# ---------------------------------------------------------------------------
# Environment
# ---------------------------------------------------------------------------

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

site_default() {
  case "$DEFAULT_SITE" in
    __*__) printf '%s' "https://iyanmahbub.github.io/IyanZign" ;;
    *) printf '%s' "$DEFAULT_SITE" ;;
  esac
}

REPOSITORY="${IYANZIGN_REPOSITORY:-$(repository_default)}"
VERSION="${IYANZIGN_VERSION:-$(version_default)}"
SITE="${IYANZIGN_SITE:-$(site_default)}"
DESTINATION="${IYANZIGN_DESTINATION:-$HOME/Documents/IyanZign}"
NO_PROFILE="${IYANZIGN_NO_PROFILE:-0}"
VERIFY_ONLY=0
WORKDIR=""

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
      --site)
        [ "$#" -ge 2 ] || fail "--site requires a URL."
        SITE="$2"
        shift 2
        ;;
      --site=*)
        SITE="${1#*=}"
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
      --no-profile)
        NO_PROFILE=1
        shift
        ;;
      --verify-only)
        VERIFY_ONLY=1
        shift
        ;;
      --help | -h)
        usage
        exit 0
        ;;
      *)
        fail "Unknown option: $1. Run with --help for usage."
        ;;
    esac
  done

  case "$REPOSITORY" in
    */*) ;;
    *) fail "The repository could not be detected. Set IYANZIGN_REPOSITORY=owner/repository." ;;
  esac
  case "$VERSION" in
    "") ;;
    [0-9]*) VERSION="v$VERSION" ;;
    v[0-9]*) ;;
    *) VERSION="" ;;
  esac
  SITE="${SITE%/}"
}

# ---------------------------------------------------------------------------
# Transport and verification
# ---------------------------------------------------------------------------

require_tool() {
  command -v "$1" >/dev/null 2>&1
}

download() {
  if require_tool curl; then
    curl --fail --silent --show-error --location --retry 3 \
      --retry-delay 2 --user-agent "$PROGRAM" --output "$2" "$1"
  elif require_tool wget; then
    wget --quiet --tries=3 --timeout=30 --user-agent="$PROGRAM" \
      --output-document="$2" "$1"
  else
    fail "curl or wget is required. Install one with 'apk add -U -q curl'."
  fi
}

fetch_text() {
  if require_tool curl; then
    curl --fail --silent --show-error --location --retry 3 \
      --retry-delay 2 --user-agent "$PROGRAM" \
      -H "Accept: application/vnd.github+json" "$1"
  elif require_tool wget; then
    wget --quiet --tries=3 --timeout=30 --user-agent="$PROGRAM" \
      --header="Accept: application/vnd.github+json" --output-document=- "$1"
  else
    fail "curl or wget is required to query the release service."
  fi
}

sha256_of() {
  if require_tool sha256sum; then
    sha256sum "$1" | awk '{print $1}'
  elif require_tool shasum; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif require_tool openssl; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  else
    fail "A SHA-256 utility (sha256sum, shasum, or openssl) is required."
  fi
}

json_field() {
  printf '%s' "$1" | tr -d '\n' |
    sed -n 's/.*"'"$2"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

# ---------------------------------------------------------------------------
# Release resolution
# ---------------------------------------------------------------------------

RELEASE_TAG=""
PACKAGE_URL=""
PACKAGE_NAME="$PACKAGE_ASSET"
PACKAGE_DIGEST=""
SUMS_URL=""

resolve_release() {
  local endpoint body
  if [ -n "$VERSION" ]; then
    endpoint="$API_ROOT/repos/$REPOSITORY/releases/tags/$VERSION"
  else
    endpoint="$API_ROOT/repos/$REPOSITORY/releases/latest"
  fi
  step "Resolving $REPOSITORY"
  detail "$endpoint"
  body="$(fetch_text "$endpoint")" ||
    fail "The release service did not answer. Check the connection and the repository name."

  RELEASE_TAG="$(json_field "$body" tag_name)"
  [ -n "$RELEASE_TAG" ] || fail "No published release was found for $REPOSITORY."

  local asset
  asset="$(printf '%s' "$body" | tr '}' '\n' |
    grep '"name"[[:space:]]*:[[:space:]]*"[^"]*\.ipa"' | head -n 1)"
  PACKAGE_URL="$(printf '%s' "$asset" |
    sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  PACKAGE_DIGEST="$(printf '%s' "$asset" |
    sed -n 's/.*"digest"[[:space:]]*:[[:space:]]*"sha256:\([a-fA-F0-9]\{64\}\)".*/\1/p' |
    head -n 1 | tr 'A-F' 'a-f')"
  SUMS_URL="$(printf '%s' "$body" | tr '}' '\n' |
    grep '"name"[[:space:]]*:[[:space:]]*"'"$SUMS_ASSET"'"' |
    sed -n 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"

  [ -n "$PACKAGE_URL" ] || fail "Release $RELEASE_TAG does not publish an .ipa package."
  PACKAGE_NAME="${PACKAGE_URL##*/}"
  detail "Tag      $RELEASE_TAG"
  detail "Package  $PACKAGE_NAME"
}

verify_package() {
  local file="$1" expected="" sums
  step "Verifying the package"
  if [ -n "$PACKAGE_DIGEST" ]; then
    expected="$PACKAGE_DIGEST"
  elif [ -n "$SUMS_URL" ]; then
    sums="$WORKDIR/sums"
    download "$SUMS_URL" "$sums"
    expected="$(awk -v name="$PACKAGE_NAME" '
      { file = $2; sub(/^\*/, "", file); if (file == name) { print tolower($1); exit } }
    ' "$sums")"
  fi
  [ -n "$expected" ] || fail "No SHA-256 digest is published for $RELEASE_TAG. Install nothing."

  local actual
  actual="$(sha256_of "$file")"
  detail "Expected $expected"
  detail "Actual   $actual"
  if [ "$actual" != "$expected" ]; then
    rm -f "$file"
    fail "Checksum mismatch. The download was discarded; run the installer again."
  fi
  info "Checksum verified against the published manifest."
}

# ---------------------------------------------------------------------------
# Staging and launcher
# ---------------------------------------------------------------------------

stage_package() {
  local file="$1"
  step "Staging the package"
  mkdir -p "$DESTINATION" || fail "Cannot create $DESTINATION."
  if [ "$file" != "$DESTINATION/$PACKAGE_NAME" ]; then
    cp "$file" "$DESTINATION/$PACKAGE_NAME" || fail "Cannot copy the package into $DESTINATION."
  fi
  chmod 0644 "$DESTINATION/$PACKAGE_NAME" 2>/dev/null || true
  detail "Saved $DESTINATION/$PACKAGE_NAME"
}

open_handoff() {
  step "Handing over to IyanZign"
  if require_tool open; then
    open "iyanzign://install?version=$RELEASE_TAG" >/dev/null 2>&1 &&
      info "The IyanZign importer was asked to open the verified package." && return 0
  fi
  if require_tool xdg-open; then
    xdg-open "iyanzign://install?version=$RELEASE_TAG" >/dev/null 2>&1 &&
      info "The IyanZign importer was asked to open the verified package." && return 0
  fi
  warn "No URL opener is available in this shell."
  detail "Open IyanZign, choose Library, and import:"
  detail "$DESTINATION/$PACKAGE_NAME"
}

install_profile_hook() {
  [ "$NO_PROFILE" = "1" ] && return 0
  local support="$HOME/.iyanzign" profile="$HOME/.profile" refresh source_path
  step "Installing the launcher hook"

  # A piped run ("curl | sh") has no stable path to resume from; record one
  # only when this script exists on disk.
  source_path=""
  if [ -f "$0" ] && [ -r "$0" ]; then
    source_path="$(cd "$(dirname "$0")" 2>/dev/null && pwd)/$(basename "$0")"
  fi
  if [ -z "$source_path" ]; then
    detail "The installer was streamed, so the launcher hook was skipped."
    return 0
  fi

  mkdir -p "$support" || {
    warn "Cannot create $support; the launcher hook was skipped."
    return 1
  }
  refresh="$support/refresh"
  cat >"$refresh" <<REFRESH
#!/bin/sh
# Refreshes IyanZign from the verified installer on the device.
exec "$source_path" --no-profile "\$@"
REFRESH
  chmod +x "$refresh"

  if [ -f "$profile" ] && grep -q "$PROFILE_MARKER" "$profile" 2>/dev/null; then
    detail "The hook is already present in ~/.profile."
    return 0
  fi

  {
    printf '\n%s\n' "$PROFILE_MARKER"
    printf '[ -x "%s" ] && export PATH="%s:\$PATH"\n' "$refresh" "$support"
    printf '[ -f "%s" ] && . "%s"\n' "$support/launcher" "$support/launcher"
  } >>"$profile" 2>/dev/null || {
    warn "Could not update ~/.profile. Source the launcher manually:"
    detail ". $support/launcher"
    return 1
  }

  cat >"$support/launcher" <<'LAUNCHER'
# IyanZign shell integration: an `iyanzign` command that opens the app, and an
# optional daily refresh that runs once per interactive shell session.
iyanzign() {
  if command -v open >/dev/null 2>&1; then
    open "iyanzign://"
  else
    "$HOME/.iyanzign/refresh" "$@"
  fi
}

if [ "${IYANZIGN_AUTOLAUNCH:-0}" = "1" ] && [ -t 0 ] && [ -x "$HOME/.iyanzign/refresh" ]; then
  stamp="$HOME/.iyanzign/last-refresh"
  now="$(date +%s 2>/dev/null || echo 0)"
  last="$(cat "$stamp" 2>/dev/null || echo 0)"
  if [ "$((now - last))" -gt 86400 ]; then
    printf '%s\n' "$now" >"$stamp" 2>/dev/null || true
    "$HOME/.iyanzign/refresh" --verify-only >/dev/null 2>&1 || true
  fi
fi
LAUNCHER
  detail "Added the launcher to ~/.profile; set IYANZIGN_AUTOLAUNCH=1 for a daily check."
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

main() {
  parse_arguments "$@"
  info "$PROGRAM  ($REPOSITORY)"

  WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/iyanzign.XXXXXX")"
  trap cleanup EXIT INT TERM

  resolve_release
  local file="$WORKDIR/$PACKAGE_NAME"
  step "Downloading $PACKAGE_NAME"
  download "$PACKAGE_URL" "$file"
  detail "Fetched $file"

  verify_package "$file"

  if [ "$VERIFY_ONLY" = "1" ]; then
    info "Verification complete. The package was not staged."
    return 0
  fi

  stage_package "$file"
  install_profile_hook || true
  open_handoff || true
  step "Finished"
  info "IyanZign $RELEASE_TAG is verified and ready to install."
  info "Open Settings > General > VPN & Device Management and trust the developer profile on first launch."
}

main "$@"
