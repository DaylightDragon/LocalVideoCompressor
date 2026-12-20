#ifndef RUNNER_GLOBAL_SHORTCUTS_PORTAL_H_
#define RUNNER_GLOBAL_SHORTCUTS_PORTAL_H_

#include <flutter_linux/flutter_linux.h>

// Exposes org.freedesktop.portal.GlobalShortcuts to Dart through the
// "dev.videocompressor.app/hotkey" method channel. Wayland compositors do not
// allow clients to grab global keys directly, so this portal is the portable
// way to ask the desktop (KDE Plasma, xdg-desktop-portal-hyprland, ...) for a
// global shortcut and to show its permission/assignment dialog.
void global_shortcuts_portal_register(FlEngine* engine);

#endif  // RUNNER_GLOBAL_SHORTCUTS_PORTAL_H_
