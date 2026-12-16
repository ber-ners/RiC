#!/bin/bash
# Uninstall the local `ric` CLI installed by scripts/install-ric-cli.sh.
#
# User data in ~/Library/Application Support/LexiContext/ is kept unless
# --purge-data --yes is supplied. The macOS Keychain is never touched.
set -euo pipefail

PREFIX="${PREFIX:-$HOME/.local}"
FORCE=0
PURGE_DATA=0
YES=0
SKILL_DIR=""

usage() {
  cat <<EOF
Usage: scripts/uninstall-ric-cli.sh [options]

Removes the CLI binary, resource bundle and installed skill copy created by
scripts/install-ric-cli.sh. Does not remove the RiC app.

Options:
  --prefix <dir>     Installation prefix (default: \$PREFIX or \$HOME/.local)
  --force            Remove files even if the installer marker/target differs
                     (does not bypass --purge-data safety checks; purge only deletes LexiContext-looking directories)
  --purge-data       Also delete the RiC data directory; requires --yes
  --yes              Confirm data deletion for --purge-data
  --skill-dir <dir>  Also remove <dir>/SKILL.md (for a manually copied skill)
  -h, --help         Show this help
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
    --force)
      FORCE=1
      shift
      ;;
    --purge-data)
      PURGE_DATA=1
      shift
      ;;
    --yes)
      YES=1
      shift
      ;;
    --skill-dir)
      [ $# -ge 2 ] || { echo "error: --skill-dir requires a directory" >&2; exit 2; }
      SKILL_DIR="$2"
      shift 2
      ;;
    --skill-dir=*)
      SKILL_DIR="${1#--skill-dir=}"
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

case "$PREFIX" in
  /*) ;;
  *) PREFIX="$(cd "$(pwd)" && pwd)/$PREFIX" ;;
esac
PREFIX="${PREFIX%/}"
[ -n "$PREFIX" ] || { echo "error: invalid prefix" >&2; exit 2; }

BIN_LINK="$PREFIX/bin/ric"
APP_DIR="$PREFIX/libexec/ric"
SHARE_DIR="$PREFIX/share/ric"
REL_TARGET="../libexec/ric/ric"

if [ "$PURGE_DATA" -eq 1 ] && [ "$YES" -ne 1 ]; then
  echo "error: --purge-data deletes all local RiC data and backups; re-run with --yes to confirm" >&2
  exit 2
fi

removed_any=0

if [ -d "$APP_DIR" ]; then
  if [ ! -f "$APP_DIR/INSTALL.json" ] && [ "$FORCE" -ne 1 ]; then
    echo "error: $APP_DIR does not contain INSTALL.json; pass --force to remove it" >&2
    exit 1
  fi
  if [ -L "$BIN_LINK" ] || [ -e "$BIN_LINK" ]; then
    if [ -L "$BIN_LINK" ] && [ "$(readlink "$BIN_LINK" || true)" = "$REL_TARGET" ]; then
      rm -f "$BIN_LINK"
      removed_any=1
    elif [ "$FORCE" -eq 1 ]; then
      rm -f "$BIN_LINK"
      removed_any=1
    else
      echo "error: $BIN_LINK is not the symlink created by install-ric-cli.sh; pass --force to remove it" >&2
      exit 1
    fi
  fi
  rm -rf "$APP_DIR"
  removed_any=1
elif [ -L "$BIN_LINK" ] && [ "$(readlink "$BIN_LINK" || true)" = "$REL_TARGET" ]; then
  rm -f "$BIN_LINK"
  removed_any=1
fi

if [ -d "$SHARE_DIR" ]; then
  rm -f "$SHARE_DIR/SKILL.md" "$SHARE_DIR/LICENSE" "$SHARE_DIR/THIRD_PARTY_NOTICES.txt"
  rmdir "$SHARE_DIR" 2>/dev/null || true
  removed_any=1
fi

if [ -n "$SKILL_DIR" ]; then
  SKILL_DIR="${SKILL_DIR%/}"
  if [ -f "$SKILL_DIR/SKILL.md" ]; then
    rm -f "$SKILL_DIR/SKILL.md"
    echo "Removed $SKILL_DIR/SKILL.md"
    removed_any=1
  fi
fi

if [ "$removed_any" -eq 0 ]; then
  echo "No ric CLI installation found under $PREFIX"
else
  echo "Removed ric CLI files under $PREFIX"
fi

if [ "$PURGE_DATA" -eq 1 ]; then
  DATA_DIR="${RIC_DATA_DIR:-$HOME/Library/Application Support/LexiContext}"
  if [ -d "$DATA_DIR" ]; then
    DATA_DIR="$(cd "$DATA_DIR" && pwd -P)"
  else
    while [ "${DATA_DIR%/}" != "$DATA_DIR" ]; do DATA_DIR="${DATA_DIR%/}"; done
  fi
  RESOLVED_HOME="$(cd "$HOME" 2>/dev/null && pwd -P || printf '%s' "${HOME%/}")"
  if [ -z "$DATA_DIR" ] || [ "$DATA_DIR" = "/" ] || [ "$DATA_DIR" = "$RESOLVED_HOME" ]; then
    echo "error: refusing to purge unsafe data directory: '${DATA_DIR:-<empty>}'" >&2
    exit 2
  fi
  case "$RESOLVED_HOME/" in
    "$DATA_DIR"/*)
      echo "error: refusing to purge an ancestor of HOME: '$DATA_DIR'" >&2
      exit 2
      ;;
  esac
  if [ -d "$DATA_DIR" ] && [ "$(basename "$DATA_DIR")" != "LexiContext" ] \
    && [ ! -f "$DATA_DIR/Learning.sqlite" ] && [ ! -f "$DATA_DIR/Lexicon.sqlite" ]; then
    echo "error: $DATA_DIR does not look like a RiC data directory (expected LexiContext or a directory containing Learning.sqlite/Lexicon.sqlite)" >&2
    exit 2
  fi
  if [ -d "$DATA_DIR" ]; then
    rm -rf "$DATA_DIR"
    echo "Deleted RiC data directory: $DATA_DIR"
  else
    echo "RiC data directory not found: $DATA_DIR"
  fi
  echo "Kept the macOS Keychain item (service com.lexicontext.app); delete it manually in Keychain Access if desired."
else
  DATA_DIR="${RIC_DATA_DIR:-$HOME/Library/Application Support/LexiContext}"
  echo "Kept local data at: $DATA_DIR"
  echo "Pass --purge-data --yes to delete it. The RiC app and Keychain item are untouched."
fi
