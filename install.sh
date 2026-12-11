#!/usr/bin/env bash
#
# Install the two optional GTK modules of the Cinnamon Global Menu applet.
#
#   ./install.sh              build the modules from module/ and install them
#   ./install.sh --prebuilt   install the libraries built on Linux Mint 22.3
#   ./install.sh --uninstall  remove the modules and the settings they use
#
# The applet itself is JavaScript and installs from Cinnamon Spices. These
# libraries add menus that the applet cannot read on its own.
set -euo pipefail

UUID="cinnamon-global-menu@mfreeman72"
APPMENU_MODULE="appmenu-gtk-module"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$HERE/module"
PREBUILT_DIR="$HERE/prebuilt/linux-mint-22.3"
MODULE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/$UUID"
OPTIONS_FILE="$MODULE_DIR/libglobalmenu-options.so"
GTK4_FILE="$MODULE_DIR/libglobalmenu-gtk4.so"
APPLET_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/cinnamon/applets/$UUID"
XSETTINGS_SCHEMA="org.cinnamon.settings-daemon.plugins.xsettings"
XSESSIONRC="$HOME/.xsessionrc"
BLOCK_START="# >>> cinnamon-globalmenu >>>"
BLOCK_END="# <<< cinnamon-globalmenu <<<"
FLATPAK_SERVICE="org.cinnamon.GlobalMenu"

info() { printf '%s\n' "$*"; }
warn() { printf '!  %s\n' "$*" >&2; }

usage() {
    cat <<'EOF'
usage: ./install.sh [--prebuilt] [--uninstall]

  --prebuilt   install the libraries in prebuilt/ instead of building them
  --uninstall  remove the modules and the settings they use
EOF
}

# Copy a library of this repository beside its target and rename it onto it:
# applications may have the old library mapped, and writing over a mapped file
# crashes them.
place_library() {
    local name="$1" target="$2" source="$PREBUILT_DIR/$1" tmp

    if [ ! -f "$source" ]; then
        warn "missing the prebuilt library $source"
        return 1
    fi

    mkdir -p "$(dirname "$target")"
    tmp="$target.tmp.$$"
    cp "$source" "$tmp"
    mv -f "$tmp" "$target"
}

# The module that reads a window's menu bar from its GTK widgets. It also
# exports the hamburger menu of header bar applications.
build_options_module() {
    if [ "$PREBUILT" = 1 ]; then
        place_library libglobalmenu-options.so "$OPTIONS_FILE" &&
            info "Installed the prebuilt Options menu module"
        return 0
    fi

    if [ ! -f "$SRC_DIR/globalmenu-options.c" ]; then
        warn "missing the Options module source at $SRC_DIR/globalmenu-options.c"
        return 0
    fi
    if ! command -v gcc >/dev/null 2>&1 || ! pkg-config --exists gtk+-3.0; then
        warn "gcc or the GTK 3 development headers are missing, so applications"
        warn "with a header bar menu will not get an Options menu. Install them:"
        warn "    apt install gcc libgtk-3-dev"
        return 0
    fi

    mkdir -p "$MODULE_DIR"
    local tmp="$OPTIONS_FILE.tmp.$$"
    if gcc -shared -fPIC -O2 -o "$tmp" "$SRC_DIR/globalmenu-options.c" \
            $(pkg-config --cflags --libs gtk+-3.0); then
        mv -f "$tmp" "$OPTIONS_FILE"
        info "Built the Options menu module at $OPTIONS_FILE"
    else
        rm -f "$tmp"
        warn "could not build the Options menu module"
    fi
}

# The library that reads the header bar menus of GTK4 applications. GTK4 has no
# module system, so the session preloads it into every application.
build_gtk4_module() {
    if [ "$PREBUILT" = 1 ]; then
        place_library libglobalmenu-gtk4.so "$GTK4_FILE" &&
            info "Installed the prebuilt GTK4 Options module"
        return 0
    fi

    if [ ! -f "$SRC_DIR/globalmenu-gtk4.c" ]; then
        warn "missing the GTK4 module source at $SRC_DIR/globalmenu-gtk4.c"
        return 0
    fi
    if ! command -v gcc >/dev/null 2>&1 || ! pkg-config --exists gio-2.0; then
        warn "gcc or the GLib development headers are missing, so GTK4 applications"
        warn "will not get an Options menu. Install them:"
        warn "    apt install gcc libglib2.0-dev"
        return 0
    fi

    mkdir -p "$MODULE_DIR"
    local tmp="$GTK4_FILE.tmp.$$"
    if gcc -shared -fPIC -O2 -o "$tmp" "$SRC_DIR/globalmenu-gtk4.c" \
            $(pkg-config --cflags --libs gio-2.0) -ldl; then
        mv -f "$tmp" "$GTK4_FILE"
        info "Built the GTK4 Options module at $GTK4_FILE"
    else
        rm -f "$tmp"
        warn "could not build the GTK4 Options module"
    fi
}

enabled_modules() {
    gsettings get "$XSETTINGS_SCHEMA" enabled-gtk-modules
}

# Print the GTK module list with the two modules added or removed, keeping the
# entries that were already there.
modules_with() {
    python3 - "$1" "$(enabled_modules)" "$APPMENU_MODULE" "$OPTIONS_FILE" <<'PY'
import ast
import sys

action, current, appmenu, options = sys.argv[1:5]

if current.startswith("@as "):
    current = current[4:]
try:
    modules = [str(entry) for entry in ast.literal_eval(current)] if current.strip() else []
except (SyntaxError, ValueError):
    modules = []

wanted = [appmenu, options]

if action == "add":
    for module in wanted:
        if module not in modules:
            modules.append(module)
    # The Options module has to be loaded before appmenu-gtk-module: it turns
    # that module off for the programs the applet leaves alone, and appmenu
    # reads the variable only once, while it is loaded.
    if appmenu in modules and modules.index(options) > modules.index(appmenu):
        modules.remove(options)
        modules.insert(modules.index(appmenu), options)
else:
    modules = [module for module in modules if module not in wanted]

print(repr(modules))
PY
}

# Cinnamon's settings daemon reads enabled-gtk-modules when it starts and only
# then publishes it over XSettings, so restart it to make the change reach the
# applications started from now on.
reload_gtk_settings() {
    local unit='app-cinnamon\x2dsettings\x2ddaemon\x2dxsettings@autostart.service'
    systemctl --user is-active "$unit" >/dev/null 2>&1 || return 0
    if systemctl --user restart "$unit" >/dev/null 2>&1; then
        info "Restarted the XSettings daemon so new applications pick up the change"
    fi
}

change_gtk_modules() {
    local action="$1" current updated

    if ! command -v gsettings >/dev/null 2>&1 ||
       ! gsettings list-schemas | grep -qx "$XSETTINGS_SCHEMA"; then
        warn "$XSETTINGS_SCHEMA is not installed; GTK3 applications will not export menus."
        return 0
    fi

    current="$(enabled_modules)"
    updated="$(modules_with "$action")"

    if [ "$updated" = "$current" ]; then
        if [ "$action" = add ]; then
            info "GTK modules already enabled"
        else
            info "GTK modules already disabled"
        fi
        return 0
    fi

    gsettings set "$XSETTINGS_SCHEMA" enabled-gtk-modules "$updated"
    if [ "$action" = add ]; then
        info "Enabled $APPMENU_MODULE and the Options module for new applications"
    else
        info "Disabled $APPMENU_MODULE and the Options module for new applications"
    fi
    reload_gtk_settings
}

# The session does not read environment.d (systemd does), so the preload is put
# into ~/.xsessionrc, which Xsession sources for cinnamon-session and everything
# it starts. The file is the user's, so only the marked block is touched.
enable_gtk4_preload() {
    [ -f "$GTK4_FILE" ] || return 0

    python3 - "$XSESSIONRC" "$GTK4_FILE" "$BLOCK_START" "$BLOCK_END" <<'PY'
import sys

path, module, start, end = sys.argv[1:5]

try:
    with open(path) as handle:
        lines = handle.read().splitlines()
except FileNotFoundError:
    lines = []

kept = []
skipping = False
for line in lines:
    if line.strip() == start:
        skipping = True
        continue
    if skipping:
        if line.strip() == end:
            skipping = False
        continue
    kept.append(line)

while kept and not kept[-1].strip():
    kept.pop()

block = [
    start,
    "# GTK4 applications keep their header bar menus inside the process (GTK4 has",
    "# no modules and exports no menus), so this library is preloaded to read them",
    "# and show them as the applet's Options menu.  It does nothing in a process",
    "# that does not load GTK4.",
    'LD_PRELOAD="%s${LD_PRELOAD:+:$LD_PRELOAD}"' % module,
    "export LD_PRELOAD",
    end,
]

with open(path, "w") as handle:
    handle.write("\n".join(kept + ([""] if kept else []) + block) + "\n")
PY
    info "Enabled the GTK4 Options preload in $XSESSIONRC"
}

disable_gtk4_preload() {
    [ -f "$XSESSIONRC" ] || return 0

    python3 - "$XSESSIONRC" "$BLOCK_START" "$BLOCK_END" <<'PY'
import os
import sys

path, start, end = sys.argv[1:4]

with open(path) as handle:
    lines = handle.read().splitlines()

kept = []
skipping = False
for line in lines:
    if line.strip() == start:
        skipping = True
        continue
    if skipping:
        if line.strip() == end:
            skipping = False
        continue
    kept.append(line)

while kept and not kept[-1].strip():
    kept.pop()

if kept:
    with open(path, "w") as handle:
        handle.write("\n".join(kept) + "\n")
else:
    os.remove(path)
PY
    info "Removed the GTK4 Options preload from $XSESSIONRC"
}

# Put the library into the environment of the running Cinnamon, so that
# applications started from now on get it without a logout. A new login reads
# it from ~/.xsessionrc.
session_preload() {
    local action="$1"

    command -v gdbus >/dev/null 2>&1 || return 0
    gdbus call --session --dest org.Cinnamon --object-path /org/Cinnamon \
        --method org.Cinnamon.Eval \
        "(function(){var p='$GTK4_FILE';var c=GLib.getenv('LD_PRELOAD')||'';var l=c.split(':').filter(function(e){return e&&e.indexOf('libglobalmenu-gtk4.so')===-1;});if('$action'==='add'){l.unshift(p);}if(l.length)GLib.setenv('LD_PRELOAD',l.join(':'),true);else GLib.unsetenv('LD_PRELOAD');return 'ok';})()" \
        >/dev/null 2>&1 || return 0

    if [ "$action" = add ] && command -v dbus-update-activation-environment >/dev/null 2>&1; then
        dbus-update-activation-environment \
            LD_PRELOAD="$GTK4_FILE${LD_PRELOAD:+:$LD_PRELOAD}" >/dev/null 2>&1 || true
    fi
}

# Flatpak applications run in a sandbox: neither the preload nor the applet's
# Options service is visible inside it. The library folder is mounted read-only,
# the library is put into LD_PRELOAD and the applet's service is opened to the
# application.
enable_flatpak_access() {
    command -v flatpak >/dev/null 2>&1 || return 0
    [ -f "$GTK4_FILE" ] || return 0

    local apps app
    apps=$(flatpak list --app --columns=application 2>/dev/null || true)
    [ -n "$apps" ] || return 0

    while IFS= read -r app; do
        [ -n "$app" ] || continue
        flatpak override --user \
            --filesystem="$MODULE_DIR:ro" \
            --env="LD_PRELOAD=$GTK4_FILE" \
            --talk-name="$FLATPAK_SERVICE" "$app" >/dev/null 2>&1 || true
    done <<< "$apps"
    info "Gave Flatpak applications the GTK4 menu reader"
}

disable_flatpak_access() {
    command -v flatpak >/dev/null 2>&1 || return 0

    local apps app
    apps=$(flatpak list --app --columns=application 2>/dev/null || true)
    [ -n "$apps" ] || return 0

    while IFS= read -r app; do
        [ -n "$app" ] || continue
        flatpak override --user \
            --nofilesystem="$MODULE_DIR" \
            --unset-env=LD_PRELOAD \
            --no-talk-name="$FLATPAK_SERVICE" "$app" >/dev/null 2>&1 || true
    done <<< "$apps"
    info "Took the GTK4 menu reader back from Flatpak applications"
}

uninstall() {
    disable_flatpak_access
    rm -rf "$MODULE_DIR"
    info "Removed $MODULE_DIR"
    disable_gtk4_preload
    session_preload remove
    change_gtk_modules remove
    info "Log out and back in to unload the modules from new applications."
}

PREBUILT=0
ACTION=install

for argument in "$@"; do
    case "$argument" in
    --prebuilt) PREBUILT=1 ;;
    --uninstall) ACTION=uninstall ;;
    -h | --help) usage; exit 0 ;;
    *)
        warn "unknown option: $argument"
        usage >&2
        exit 2
        ;;
    esac
done

if [ "$ACTION" = uninstall ]; then
    uninstall
    exit 0
fi

if [ ! -d "$APPLET_DIR" ]; then
    warn "The Cinnamon Global Menu applet is not installed."
    warn "Install it from Cinnamon Spices first, then run this script."
fi

build_options_module
build_gtk4_module
change_gtk_modules add
enable_gtk4_preload
session_preload add
enable_flatpak_access

info "Log out and back in, then restart the applications whose menus you want."
