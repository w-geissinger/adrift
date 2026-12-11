#!/bin/bash
# Build the KDE Store archive: dist/adrift-<version>.tar.gz
#
# The archive holds one folder, adrift/, with the plugin package (metadata.json at its top)
# plus LICENSE. It installs with "Get New Wallpaper Plugins" or:
#   kpackagetool6 --type Plasma/Wallpaper --install dist/adrift-<version>.tar.gz
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
pkg="$here/package"
meta="$pkg/metadata.json"
version="$(sed -n 's/.*"Version": *"\([^"]*\)".*/\1/p' "$meta")"
[ -n "$version" ] || { echo "No Version in $meta" >&2; exit 1; }

host() {   # inside a Distrobox, run host tools through distrobox-host-exec
    if [ -e /run/.containerenv ] && command -v distrobox-host-exec >/dev/null; then
        distrobox-host-exec "$@"
    else
        "$@"
    fi
}

# Always ship shaders built from the current source.
"$here/install.sh" --compile
for q in nebula sky; do
    [ "$pkg/contents/shaders/$q.frag.qsb" -nt "$pkg/contents/shaders/adrift.frag" ] ||
        { echo "$q.frag.qsb is older than adrift.frag: install Qt's qsb and retry." >&2; exit 1; }
done

out="$here/dist/adrift-$version.tar.gz"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$here/dist" "$stage/adrift"
cp -a "$pkg/." "$stage/adrift/"
cp "$here/LICENSE" "$stage/adrift/"
tar -C "$stage" --owner=0 --group=0 --numeric-owner -czf "$out" adrift
echo "Built $out"

# Check that Plasma's package tool accepts it, installing into a throwaway folder.
if host sh -c 'command -v kpackagetool6' >/dev/null 2>&1; then
    check="$(mktemp -d "$here/dist/.check.XXXXXX")"
    host env XDG_DATA_HOME="$check" kpackagetool6 --type Plasma/Wallpaper --install "$out" >/dev/null
    rm -rf "$check"
    echo "kpackagetool6 accepted the archive."
else
    echo "kpackagetool6 not found; skipped the install check."
fi
