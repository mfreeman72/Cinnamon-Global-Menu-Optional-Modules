# Cinnamon Global Menu: optional GTK modules

Two small C libraries add menus that the
[Cinnamon Global Menu applet](https://github.com/mfreeman72/Cinnamon-Global-Menu-Applet)
cannot read on its own:

- `libglobalmenu-options.so` reads a window's menu from its GTK widgets, so GTK3
  applications show their menu bar in the panel, icons included. It also reads
  the hamburger menu of header bar applications.
- `libglobalmenu-gtk4.so` does the same for GTK4 applications, which have no
  module system and export no menus. The session preloads it into every
  application, where it does nothing unless GTK4 is loaded.

The applet installs from Cinnamon Spices and works without these libraries. The
Spices repository accepts JavaScript only, so the libraries live here.

## Install

1. Install the applet from Cinnamon Spices: right-click the panel, **Applets**,
   **Download**, "Cinnamon Global Menu".
2. Get this repository and run the installer in it:

```sh
git clone https://github.com/mfreeman72/Cinnamon-Global-Menu-Optional-Modules
cd Cinnamon-Global-Menu-Optional-Modules

./install.sh              # build from module/
./install.sh --prebuilt   # use the libraries built on Linux Mint 22.3
```

3. Log out and back in. Restart the applications whose menus you want to see.

## Remove

```sh
./install.sh --uninstall
```

This removes the libraries and the settings they use. The applet stays.

## What is in the repository

```
install.sh                     installs and removes the modules
module/globalmenu-options.c    sources
module/globalmenu-gtk4.c
prebuilt/linux-mint-22.3/      the libraries built on Linux Mint 22.3, x86-64
SHA256SUMS                     checksums of the sources and the libraries
```

## Requirements

- Cinnamon 6.4 or newer, GTK 3.24, GLib 2.72 or newer, on an X11 session.
- To build the sources: `gcc`, `pkg-config`, `libgtk-3-dev` and
  `libglib2.0-dev`. On Linux Mint and Ubuntu:
  `apt install gcc pkg-config libgtk-3-dev libglib2.0-dev`
- The prebuilt libraries were built on Linux Mint 22.3 (x86-64) and are only
  meant for that release.

## What the installer changes

- `~/.local/state/cinnamon-global-menu@mfreeman72/`: the two libraries, and the
  list of ignored programs that the applet writes there.
- `enabled-gtk-modules` in the Cinnamon XSettings schema: the Options module
  comes before `appmenu-gtk-module`, which it depends on.
- `~/.xsessionrc`: one marked block that preloads the GTK4 library.
- The `LD_PRELOAD` of the running Cinnamon, until the next login.
- One Flatpak user override per installed application: read-only access to the
  library folder, the preload and the applet's Options service.

## Check the libraries first

These libraries run inside every GTK application of your session. Build them
from `module/` if you can. If you use the prebuilt ones, compare the checksums
with the files you received:

```sh
sha256sum -c SHA256SUMS
```
