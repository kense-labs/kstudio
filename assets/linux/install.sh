#!/bin/sh
# Installs KStudio for you (no root needed): the app in ~/.local/share/kstudio-app,
# the `kstudio` command in ~/.local/bin, and KStudio in your desktop's app menu.
# Run it again to update. `./install.sh --uninstall` takes it all out again
# (your settings in ~/.config/kstudio stay).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
dest=$data/kstudio-app
bin=$HOME/.local/bin
entry=$data/applications/kstudio.desktop
icon=$data/icons/hicolor/512x512/apps/kstudio.png

if [ "${1:-}" = --uninstall ]; then
    [ "$(readlink "$bin/kstudio" 2>/dev/null)" = "$dest/kstudio" ] && rm -f "$bin/kstudio"
    rm -rf "$dest" "$entry" "$icon"
    echo "KStudio is uninstalled. Your settings are still in ~/.config/kstudio."
    exit 0
fi

rm -rf "$dest"
mkdir -p "$dest" "$bin" "$(dirname "$entry")" "$(dirname "$icon")"
cp -R "$here/kstudio" "$here/agents" "$dest/"
ln -sf "$dest/kstudio" "$bin/kstudio"
cp "$here/kstudio.png" "$icon"
sed "s|^Exec=.*|Exec=$dest/kstudio|" "$here/kstudio.desktop" > "$entry"
command -v update-desktop-database >/dev/null && update-desktop-database "$(dirname "$entry")" 2>/dev/null || true

echo "KStudio is installed: open it from your app menu, or run \`kstudio\`."
case ":$PATH:" in
    *":$bin:"*) ;;
    *) echo "To use \`kstudio\` in a terminal, add $bin to your PATH." ;;
esac
