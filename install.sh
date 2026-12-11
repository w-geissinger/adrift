#!/bin/bash
# Install the Adrift wallpaper for the current user (KDE Plasma 6).
#
#   ./install.sh            compile the shader, link the plugin, apply it to every monitor
#   ./install.sh --no-apply compile and link only (pick it in Desktop and Wallpaper yourself)
#   ./install.sh --restore  put every monitor back on the default image wallpaper
#   ./install.sh --compile  compile the shaders only (used by release.sh)
#
# The plugin is symlinked, so edits here take effect after: systemctl --user restart plasma-plasmashell
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
pkg="$here/package"
id="$(sed -n 's/.*"Id": *"\([^"]*\)".*/\1/p' "$pkg/metadata.json")"
[ -n "$id" ] || { echo "No Id in $pkg/metadata.json" >&2; exit 1; }

# Inside a Distrobox, host tools (qsb, qdbus) are reached through distrobox-host-exec.
host() {
    if [ -e /run/.containerenv ] && command -v distrobox-host-exec >/dev/null; then
        distrobox-host-exec "$@"
    else
        "$@"
    fi
}

# Plasma reads plugins from the host user's home. Inside a Distrobox created with its own
# home (--home), $HOME is the box's home, so ask for the host's.
plasma_home="$HOME"
if [ -e /run/.containerenv ]; then
    plasma_home="${DISTROBOX_HOST_HOME:-$HOME}"
fi
dest="$plasma_home/.local/share/plasma/wallpapers/$id"

find_tool() {   # first of the given commands that exists on the host
    for t in "$@"; do
        if host sh -c "command -v '$t'" >/dev/null 2>&1; then echo "$t"; return; fi
    done
}

plasma_script() {
    local qdbus
    qdbus="$(find_tool qdbus-qt6 qdbus6 qdbus)"
    [ -n "$qdbus" ] || { echo "qdbus not found; set the wallpaper in Desktop and Wallpaper instead." >&2; exit 1; }
    host "$qdbus" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$1"
}

if [ "${1:-}" = "--restore" ]; then
    plasma_script "desktops().forEach(function (d) { d.wallpaperPlugin = 'org.kde.image'; });"
    echo "Restored the image wallpaper on every monitor."
    exit 0
fi

# Compile the shader if Qt's shader baker is available; otherwise use the committed .qsb.
qsb="$(find_tool qsb-qt6 qsb /usr/lib64/qt6/bin/qsb /usr/lib/qt6/bin/qsb)"
if [ -n "$qsb" ]; then
    src="$pkg/contents/shaders/adrift.frag"
    host "$qsb" --glsl "300 es,150,330" -D NEBULA_PASS -o "$pkg/contents/shaders/nebula.frag.qsb" "$src"
    host "$qsb" --glsl "300 es,150,330" -o "$pkg/contents/shaders/sky.frag.qsb" "$src"
    echo "Compiled shaders with $qsb."
elif [ ! -f "$pkg/contents/shaders/sky.frag.qsb" ]; then
    echo "No qsb found and no compiled shader present (install qt6-qtshadertools / qt6-shader-baker)." >&2
    exit 1
fi
[ "${1:-}" = "--compile" ] && exit 0

# A copy installed from the KDE Store (or kpackagetool6) is a real folder at the same path.
if [ -d "$dest" ] && [ ! -L "$dest" ]; then
    echo "$dest is an installed copy of Adrift. Remove it first:" >&2
    echo "  kpackagetool6 --type Plasma/Wallpaper --remove $id" >&2
    exit 1
fi
mkdir -p "$(dirname "$dest")"
ln -sfnT "$pkg" "$dest"
echo "Linked $dest -> $pkg"

if [ "${1:-}" != "--no-apply" ]; then
    plasma_script "desktops().forEach(function (d) { d.wallpaperPlugin = '$id'; });"
    echo "Applied Adrift to every monitor."
fi
