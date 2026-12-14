#!/usr/bin/env -S gjs -m
//
// kayra-theme-probe.gjs - Read the palette of the active GTK3 theme.
//
// Prints one JSON object with the colors used by Waybar, Fuzzel and SwayNC,
// plus the optional Adwaita palette and the light/dark hint used by the
// Alacritty color sync:
//   {"bg":"#rrggbb","surface":"#rrggbb","fg":"#rrggbb",
//    "selected_bg":"#rrggbb","selected_fg":"#rrggbb",
//    "warning":"#rrggbb","error":"#rrggbb",
//    "success":"#rrggbb","accent":"#rrggbb",
//    "is_dark":true,"palette_available":true,
//    "palette":{"red_1":"#rrggbb", ...}}
//
// The colors are read with Gtk.StyleContext.lookup_color() from the standard
// theme color names. No window is created and nothing is read from the screen,
// so the probe does not steal focus, touch the sway layout or disturb the
// session.
//
// The seven core colors are required: a missing color or a color with alpha < 1
// is an error and the script exits with status 1 without printing a partial
// object. The palette and the extra semantic colors are optional; a theme that
// does not define them still produces valid core colors.
//
// Usage: kayra-theme-probe.gjs
// Exit: 0 on success, 1 on error (message on stderr).
//
// Used commands: gjs, GTK3 (Gtk-3.0 typelib).
//
// This is a user script and must be run inside the desktop session; GTK needs
// a display connection. It does not use a window.

import Gtk from 'gi://Gtk?version=3.0';
import System from 'system';

const COLORS = {
    bg: 'theme_bg_color',
    surface: 'theme_base_color',
    fg: 'theme_fg_color',
    selected_bg: 'theme_selected_bg_color',
    selected_fg: 'theme_selected_fg_color',
    warning: 'warning_color',
    error: 'error_color',
};

// Adwaita palette names used to build the Alacritty ANSI colors.
const PALETTE = [
    'blue_1', 'blue_2', 'blue_3', 'blue_4', 'blue_5',
    'green_1', 'green_2', 'green_3', 'green_4', 'green_5',
    'yellow_1', 'yellow_2', 'yellow_3', 'yellow_4', 'yellow_5',
    'red_1', 'red_2', 'red_3', 'red_4', 'red_5',
    'purple_1', 'purple_2', 'purple_3', 'purple_4', 'purple_5',
    'dark_1', 'dark_2', 'dark_3', 'dark_4', 'dark_5',
    'light_1', 'light_2', 'light_3', 'light_4', 'light_5',
    'orange_4',
];

function toHex(color) {
    const part = value => Math.round(value * 255).toString(16).padStart(2, '0');
    return '#' + part(color.red) + part(color.green) + part(color.blue);
}

function relativeLuminance(hex) {
    const channel = value => {
        const c = parseInt(hex.slice(value, value + 2), 16) / 255;
        return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * channel(1) + 0.7152 * channel(3) + 0.0722 * channel(5);
}

Gtk.init(null);

const context = new Gtk.StyleContext();
const result = {};
let failed = false;

function lookupOpaque(name) {
    const [ok, color] = context.lookup_color(name);

    if (!ok || Math.abs(color.alpha - 1) > 1e-6)
        return null;

    return toHex(color);
}

for (const [key, name] of Object.entries(COLORS)) {
    const value = lookupOpaque(name);

    if (value === null) {
        printerr(`kayra-theme-probe: theme color is not defined or opaque: ${name}`);
        failed = true;
        continue;
    }

    result[key] = value;
}

if (failed)
    System.exit(1);

const success = lookupOpaque('success_color');
if (success !== null)
    result.success = success;

// accent_color is not present in every theme; the selection color is a safe
// fallback because it is the theme's main accent in GTK.
result.accent = lookupOpaque('accent_color') || result.selected_bg;

result.is_dark = relativeLuminance(result.bg) < 0.5;

const palette = {};
let paletteAvailable = true;
for (const name of PALETTE) {
    const value = lookupOpaque(name);
    if (value === null) {
        paletteAvailable = false;
        continue;
    }
    palette[name] = value;
}

result.palette = palette;
result.palette_available = paletteAvailable;

print(JSON.stringify(result));
