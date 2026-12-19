#!/bin/bash
# Build and install the native `ric` CLI without sudo.
#
# Default layout (PREFIX defaults to ~/.local):
#   $PREFIX/bin/ric                                  symlink -> ../libexec/ric/ric
#   $PREFIX/libexec/ric/ric                          executable
#   $PREFIX/libexec/ric/LexiContextCore_RiCCLIKit.bundle  bundled lexicons
#   $PREFIX/libexec/ric/INSTALL.json                 installer marker
#   $PREFIX/share/ric/SKILL.md                       agent skill instructions
#   $PREFIX/share/ric/LICENSE
#   $PREFIX/share/ric/THIRD_PARTY_NOTICES.txt
#
# Re-running this script updates an existing installation in place.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
SKIP_BUILD=0
FORCE=0

usage() {
  cat <<EOF
Usage: scripts/install-ric-cli.sh [options]

Builds the release \`ric\` binary from this checkout and installs it locally
without requesting an administrator password.

Options:
  --prefix <dir>   Installation prefix (default: \$PREFIX or \$HOME/.local)
  --skip-build     Reuse the existing release build in .build/release
  --force          Replace an existing bin/ric not managed by this script
  -h, --help       Show this help

After installation, add <prefix>/bin to PATH. Re-run this script to update.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      [ $# -ge 2 ] || { echo "error: --prefix requires a directory" >&2; exit 2; }
      PREFIX="$2"
      shift 2
      ;;
    --prefix=*)
      PREFIX="${1#--prefix=}"
      shift
      ;;
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: RiC CLI requires macOS 14 or later" >&2
  exit 1
fi

case "$PREFIX" in
  /*) ;;
  *) PREFIX="$(cd "$(pwd)" && pwd)/$PREFIX" ;;
esac
PREFIX="${PREFIX%/}"
[ -n "$PREFIX" ] || { echo "error: invalid prefix" >&2; exit 2; }

BIN_DIR="$PREFIX/bin"
LIBEXEC_DIR="$PREFIX/libexec"
APP_DIR="$LIBEXEC_DIR/ric"
SHARE_DIR="$PREFIX/share/ric"
BIN_LINK="$BIN_DIR/ric"
REL_TARGET="../libexec/ric/ric"
BUNDLE_NAME="LexiContextCore_RiCCLIKit.bundle"

# Escape a string for embedding in a JSON double-quoted value. Bash 3.2 on
# macOS has no dependency-free alternative, so walk the string byte by byte.
json_escape() {
  local s=$1 out="" i c code
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case "$c" in
      \\) out="$out\\\\" ;;
      \") out="$out\\\"" ;;
      $'\n') out="$out\\n" ;;
      $'\r') out="$out\\r" ;;
      $'\t') out="$out\\t" ;;
      *)
        code="$(printf '%d' "'$c" 2>/dev/null || true)"
        case "$code" in
          ''|*[!0-9]*) out="$out$c" ;;
          *)
            if [ "$code" -lt 32 ]; then
              out="$out$(printf '\\u%04x' "$code")"
            else
              out="$out$c"
            fi
            ;;
        esac
        ;;
    esac
  done
  printf '%s' "$out"
}

if [ "$SKIP_BUILD" -eq 0 ]; then
  if ! command -v swift >/dev/null 2>&1; then
    echo "error: Swift 6 toolchain not found; install Xcode or Command Line Tools, or pass --skip-build with an existing .build/release" >&2
    exit 1
  fi
  echo "Building release ric from $REPO_ROOT ..." >&2
  (cd "$REPO_ROOT" && swift build -c release --product ric) >&2
fi

if command -v swift >/dev/null 2>&1; then
  BUILD_DIR="$(cd "$REPO_ROOT" && swift build -c release --product ric --show-bin-path 2>/dev/null || true)"
else
  BUILD_DIR=""
fi
if [ -z "$BUILD_DIR" ]; then
  BUILD_DIR="$REPO_ROOT/.build/release"
fi
BUILT_BIN="$BUILD_DIR/ric"
BUILT_BUNDLE="$BUILD_DIR/$BUNDLE_NAME"

if [ ! -x "$BUILT_BIN" ]; then
  echo "error: built binary not found at $BUILT_BIN" >&2
  exit 1
fi
if [ ! -d "$BUILT_BUNDLE" ]; then
  echo "error: bundled lexicon resources not found at $BUILT_BUNDLE; run swift build -c release --product ric first" >&2
  exit 1
fi

VERSION="$("$BUILT_BIN" --version 2>/dev/null | awk '{print $2}')"
if [ -z "$VERSION" ]; then
  echo "error: built ric binary failed its --version check" >&2
  exit 1
fi

if [ -L "$BIN_LINK" ]; then
  EXISTING_TARGET="$(readlink "$BIN_LINK" || true)"
  if [ "$EXISTING_TARGET" != "$REL_TARGET" ] && [ "$FORCE" -ne 1 ]; then
    echo "error: $BIN_LINK already points to $EXISTING_TARGET; pass --force to replace it" >&2
    exit 1
  fi
elif [ -e "$BIN_LINK" ] && [ "$FORCE" -ne 1 ]; then
  echo "error: $BIN_LINK exists and is not managed by this installer; pass --force to replace it" >&2
  exit 1
fi

mkdir -p "$BIN_DIR" "$LIBEXEC_DIR" "$SHARE_DIR"
if [ ! -w "$BIN_DIR" ] || [ ! -w "$LIBEXEC_DIR" ] || [ ! -w "$SHARE_DIR" ]; then
  echo "error: installation prefix is not writable: $PREFIX (choose --prefix \$HOME/.local or a directory you own)" >&2
  exit 1
fi

STAGE_DIR="$(mktemp -d "$LIBEXEC_DIR/.ric-stage.XXXXXX")"
TMP_LINK="$BIN_DIR/.ric-link.$$"
cleanup() {
  if [ -n "${STAGE_DIR:-}" ]; then
    rm -rf "$STAGE_DIR" 2>/dev/null || true
  fi
  rm -f "$TMP_LINK" 2>/dev/null || true
  rm -f "$SHARE_DIR"/.*.tmp.$$ 2>/dev/null || true
}
trap cleanup EXIT

cp "$BUILT_BIN" "$STAGE_DIR/ric"
chmod 755 "$STAGE_DIR/ric"
cp -R "$BUILT_BUNDLE" "$STAGE_DIR/$BUNDLE_NAME"
cat > "$STAGE_DIR/INSTALL.json" <<EOF
{
  "name": "ric",
  "version": "$(json_escape "$VERSION")",
  "prefix": "$(json_escape "$PREFIX")",
  "binary": "$(json_escape "$APP_DIR/ric")",
  "resourceBundle": "$(json_escape "$APP_DIR/$BUNDLE_NAME")",
  "installedAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF

OLD_APP="$LIBEXEC_DIR/.ric-old.$$"
OLD_BIN=""
if [ -d "$APP_DIR" ]; then
  mv "$APP_DIR" "$OLD_APP"
fi
if [ -e "$BIN_LINK" ] || [ -L "$BIN_LINK" ]; then
  OLD_BIN="$BIN_DIR/.ric-old.$$"
  mv "$BIN_LINK" "$OLD_BIN"
fi

rollback() {
  rm -rf "$APP_DIR" 2>/dev/null || true
  if [ -n "$OLD_BIN" ] && { [ -e "$OLD_BIN" ] || [ -L "$OLD_BIN" ]; }; then
    rm -f "$BIN_LINK" 2>/dev/null || true
    mv "$OLD_BIN" "$BIN_LINK" 2>/dev/null || true
  else
    rm -f "$BIN_LINK" 2>/dev/null || true
  fi
  if [ -d "$OLD_APP" ]; then
    mv "$OLD_APP" "$APP_DIR" 2>/dev/null || true
  fi
  echo "error: installation failed and previous files were restored" >&2
}

if ! mv "$STAGE_DIR" "$APP_DIR"; then
  rollback
  exit 1
fi
STAGE_DIR=""
if ! ln -s "$REL_TARGET" "$TMP_LINK" || ! mv "$TMP_LINK" "$BIN_LINK"; then
  rollback
  exit 1
fi
if ! "$BIN_LINK" --version >/dev/null 2>&1; then
  rollback
  exit 1
fi
rm -rf "$OLD_APP" 2>/dev/null || true
if [ -n "$OLD_BIN" ]; then
  rm -f "$OLD_BIN" 2>/dev/null || true
fi

# Remove stale rollback leftovers from previously interrupted upgrades.
# Only touch our own .ric-old.* entries; never follow symlinks.
find "$LIBEXEC_DIR" "$BIN_DIR" -maxdepth 1 -name '.ric-old.*' -exec rm -rf {} + 2>/dev/null || true

for asset in SKILL.md LICENSE THIRD_PARTY_NOTICES.txt; do
  if [ -f "$REPO_ROOT/$asset" ]; then
    cp "$REPO_ROOT/$asset" "$SHARE_DIR/.$asset.tmp.$$"
    mv "$SHARE_DIR/.$asset.tmp.$$" "$SHARE_DIR/$asset"
  fi
done

echo "Installed ric $VERSION"
echo "  binary:   $BIN_LINK -> $REL_TARGET"
echo "  stores:   $APP_DIR"
echo "  skill:    $SHARE_DIR/SKILL.md"
echo ""
echo "Ensure $BIN_DIR is on PATH, then run:"
echo "  ric version"
echo "  ric doctor"
echo "  ric --help"
