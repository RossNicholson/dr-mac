#!/bin/bash
#
# vendor-clamav.sh: fetch the pinned ClamAV release into Vendor/clamav.
#
# Uses Cisco's own notarized universal macOS package (so nothing is compiled
# here), checks its SHA-256, and keeps only what Dr. Mac runs: clamd (the
# scanner), freshclam (the definitions updater), clamscan (handy for tests) and
# their libraries. Their rpath is pointed inside the bundle instead of
# /usr/local/clamav. The build phase signs every Mach-O with our Developer ID.
#
# Also keeps the matching source tarball (ClamAV is GPL-2.0): every Dr. Mac
# release ships it next to the DMG.
#
#   scripts/vendor-clamav.sh            no-op when already vendored
#   scripts/vendor-clamav.sh --force    fetch again
set -euo pipefail

CLAMAV_VERSION="1.5.5"
PKG_SHA256="b69eecbfc4eba394d7ee44b07abe9d0215801c14819465876b6e5c739205fb51"
SRC_SHA256="90284644e5568732c15fc4f4312fd0f09ac14c14e5b29fba3909d4da4e281b1e"

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR="$REPO/Vendor"
DEST="$VENDOR/clamav"
STAMP="$DEST/.version"
BASE="https://github.com/Cisco-Talos/clamav/releases/download/clamav-$CLAMAV_VERSION"
PKG="clamav-$CLAMAV_VERSION.macos.universal.pkg"
SRC="clamav-$CLAMAV_VERSION.tar.gz"

if [[ "${1:-}" != "--force" && -f "$STAMP" && "$(cat "$STAMP")" == "$CLAMAV_VERSION" \
      && -f "$VENDOR/ClamAV-$CLAMAV_VERSION-source.tar.gz" ]]; then
  exit 0
fi

fail() { echo "vendor-clamav: $1" >&2; exit 1; }

mkdir -p "$VENDOR/downloads"
fetch() { # name sha
  local file="$VENDOR/downloads/$1"
  if [[ ! -f "$file" ]] || [[ "$(shasum -a 256 "$file" | awk '{print $1}')" != "$2" ]]; then
    echo "vendor-clamav: downloading $1"
    curl -fsSL --retry 3 -o "$file.part" "$BASE/$1" || fail "download of $1 failed"
    mv "$file.part" "$file"
  fi
  [[ "$(shasum -a 256 "$file" | awk '{print $1}')" == "$2" ]] || fail "$1 does not match its pinned SHA-256"
}
fetch "$PKG" "$PKG_SHA256"
fetch "$SRC" "$SRC_SHA256"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pkgutil --expand-full "$VENDOR/downloads/$PKG" "$WORK/x" >/dev/null || fail "could not expand $PKG"
ROOT_P="$WORK/x/clamav-$CLAMAV_VERSION.macos.universal-programs.pkg/Payload/usr/local/clamav"
ROOT_L="$WORK/x/clamav-$CLAMAV_VERSION.macos.universal-libraries.pkg/Payload/usr/local/clamav"
[[ -d "$ROOT_P/bin" && -d "$ROOT_L/lib" ]] || fail "unexpected package layout"

rm -rf "$DEST"
mkdir -p "$DEST/bin" "$DEST/lib" "$DEST/certs" "$DEST/licenses"
cp "$ROOT_P/sbin/clamd" "$ROOT_P/bin/freshclam" "$ROOT_P/bin/clamscan" "$DEST/bin/"
# Only the real files of the libraries the programs load (no static archive,
# no headers), plus the version-named links the loader asks for
for lib in libclamav.12 libfreshclam.4 libclammspack.0 libclamunrar.12 libclamunrar_iface.12; do
  real="$(readlink "$ROOT_L/lib/$lib.dylib")" || fail "missing $lib"
  cp "$ROOT_L/lib/$real" "$DEST/lib/$lib.dylib"
done
# libclamav looks for RAR support by this name (LD_LIBRARY_PATH points here)
ln -s libclamunrar_iface.12.dylib "$DEST/lib/libclamunrar_iface.dylib"
cp "$ROOT_P/etc/certs/"* "$DEST/certs/"

tar -xzf "$VENDOR/downloads/$SRC" -C "$WORK" "clamav-$CLAMAV_VERSION/COPYING.txt" "clamav-$CLAMAV_VERSION/COPYING" \
  || fail "could not unpack the licence files from $SRC"
cp "$WORK/clamav-$CLAMAV_VERSION/COPYING.txt" "$DEST/licenses/COPYING.txt"
cp "$WORK/clamav-$CLAMAV_VERSION/COPYING/"* "$DEST/licenses/"

# Look for libraries next to the programs, never in /usr/local/clamav
for f in "$DEST"/bin/* "$DEST"/lib/*.12.dylib "$DEST"/lib/*.0.dylib "$DEST"/lib/*.4.dylib; do
  # (No --remove-signature first: older install_name_tool can't edit a
  # binary whose signature was stripped. Editing invalidates it; we re-sign.)
  while read -r rp; do
    install_name_tool -delete_rpath "$rp" "$f" 2>/dev/null || true
  done < <(otool -l "$f" | awk '/LC_RPATH/{getline; getline; print $2}' | sort -u)
done
# A leftover /usr/local rpath would load a system-installed ClamAV's libraries
for f in "$DEST"/bin/* "$DEST"/lib/*; do
  [[ -L "$f" ]] && continue
  otool -l "$f" | grep -A2 LC_RPATH | grep -q "/usr/local" && fail "$(basename "$f") still looks in /usr/local"
done
for f in "$DEST"/bin/*; do
  install_name_tool -add_rpath "@executable_path/../lib" "$f" || fail "could not set the library path in $(basename "$f")"
done
for f in "$DEST"/lib/*; do
  [[ -L "$f" ]] && continue
  install_name_tool -add_rpath "@loader_path" "$f" || fail "could not set the library path in $(basename "$f")"
done
# install_name_tool breaks the arm64 slices' signatures: re-sign ad hoc so the
# programs run from Vendor/ (the build signs them properly)
for f in "$DEST"/lib/* "$DEST"/bin/*; do
  [[ -L "$f" ]] && continue
  codesign --force --sign - "$f" || fail "could not sign $(basename "$f")"
done

cp "$VENDOR/downloads/$SRC" "$VENDOR/ClamAV-$CLAMAV_VERSION-source.tar.gz"
echo "$CLAMAV_VERSION" > "$STAMP"
echo "vendor-clamav: ClamAV $CLAMAV_VERSION ready in Vendor/clamav"
