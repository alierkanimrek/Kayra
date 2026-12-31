#!/usr/bin/env -S gjs -m
//
// kayra-welcome.gjs - First-login welcome guide for Kayra OS.
//
// Shows a short, user-focused introduction to the Kayra desktop once per
// user. The guide has five pages: welcome, Waybar, shortcuts, tools and a
// read-only system summary. Texts come from the i18n_WELCOME array of the
// active language file through i18n.sh; all shortcut and Waybar descriptions
// are embedded defaults and are not read from the user configuration.
//
// Usage:
//   kayra-welcome.gjs                open the guide (application menu)
//   kayra-welcome.gjs --first-login  open only while ~/.config/kayra/.welcome
//                                    exists; closing it removes the marker
//
// The marker is removed when the window closes. The guide does not change any
// settings and does not use the network. It reads only local display data
// (user name, OS release, host name, locale, CPU, memory, root filesystem
// usage and uptime); none of it is stored or sent anywhere.
//
// Used libraries: i18n.sh (through the fixed bash helper invocation)
// Used commands: gjs, bash, jq, GTK4, Libadwaita
//

import System from 'system';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gdk from 'gi://Gdk?version=4.0';
import Gtk from 'gi://Gtk?version=4.0';
import Adw from 'gi://Adw?version=1';

const APP_ID = 'os.kayra.Welcome';
const MARKER = GLib.build_filenamev([
    GLib.get_home_dir(), '.config', 'kayra', '.welcome',
]);
const LOGO_PATH = '/usr/share/kayra/logos/kayra-os-logo.png';

const FIRST_LOGIN = ARGV.includes('--first-login');

if (FIRST_LOGIN && !GLib.file_test(MARKER, GLib.FileTest.EXISTS)) {
    System.exit(0);
}

function runBash(script) {
    const proc = Gio.Subprocess.new(
        ['/usr/bin/bash', '-c', script],
        Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_PIPE);

    const [, stdout, stderr] = proc.communicate_utf8(null, null);
    if (!proc.get_successful())
        throw new Error(stderr || 'i18n helper failed');
    return stdout;
}

let T;
let LANG_CODE = '';
try {
    T = JSON.parse(runBash(
        '. /usr/lib/kayra/i18n.sh; i18n_json i18n_WELCOME'));
    LANG_CODE = runBash(
        '. /usr/lib/kayra/i18n.sh; printf "%s" "$I18N_LANG_CODE"').trim();
} catch (e) {
    logError(e, 'kayra-welcome: cannot load translations');
    System.exit(1);
}

function fmt(text, values = {}) {
    return text.replace(/\{([A-Z_]+)\}/g, (match, key) =>
        Object.prototype.hasOwnProperty.call(values, key)
            ? String(values[key])
            : match);
}

function readText(path) {
    try {
        const [ok, bytes] = GLib.file_get_contents(path);
        if (!ok)
            return null;
        return new TextDecoder('utf-8').decode(bytes);
    } catch (e) {
        return null;
    }
}

function formatUptime() {
    const text = readText('/proc/uptime');
    if (!text)
        return T.VALUE_UNAVAILABLE;

    const seconds = Math.floor(parseFloat(text.split(/\s+/)[0]));
    if (!Number.isFinite(seconds) || seconds < 0)
        return T.VALUE_UNAVAILABLE;

    const days = Math.floor(seconds / 86400);
    const hours = Math.floor((seconds % 86400) / 3600);
    const minutes = Math.floor((seconds % 3600) / 60);

    const parts = [];
    if (days > 0)
        parts.push(`${days}d`);
    if (hours > 0 || days > 0)
        parts.push(`${hours}h`);
    parts.push(`${minutes}m`);
    return parts.join(' ');
}

function formatBytes(bytes) {
    if (!Number.isFinite(bytes) || bytes < 0)
        return T.VALUE_UNAVAILABLE;
    return GLib.format_size(bytes);
}

function osPrettyName() {
    const text = readText('/etc/os-release');
    if (text) {
        const match = text.match(/^PRETTY_NAME="?([^"\n]*)"?$/m);
        if (match && match[1])
            return match[1];
    }
    return 'Kayra OS';
}

function cpuModel() {
    const text = readText('/proc/cpuinfo');
    if (!text)
        return T.VALUE_UNAVAILABLE;
    const match = text.match(/^model name\s*:\s*(.+)$/m);
    return match && match[1] ? match[1].trim() : T.VALUE_UNAVAILABLE;
}

function memoryInfo() {
    const text = readText('/proc/meminfo');
    if (!text)
        return T.VALUE_UNAVAILABLE;

    const totalMatch = text.match(/^MemTotal:\s+(\d+)\s+kB/m);
    const availableMatch = text.match(/^MemAvailable:\s+(\d+)\s+kB/m);
    if (!totalMatch)
        return T.VALUE_UNAVAILABLE;

    const total = Number(totalMatch[1]) * 1024;
    if (availableMatch) {
        const available = Number(availableMatch[1]) * 1024;
        return `${formatBytes(total - available)} / ${formatBytes(total)}`;
    }
    return formatBytes(total);
}

function diskUsage() {
    try {
        const root = Gio.File.new_for_path('/');
        const info = root.query_filesystem_info(
            'filesystem::size,filesystem::free', null);
        const size = info.get_attribute_uint64('filesystem::size');
        const free = info.get_attribute_uint64('filesystem::free');
        if (size > 0)
            return `${formatBytes(size - free)} / ${formatBytes(size)}`;
    } catch (e) {
        // fall through to the unavailable value
    }
    return T.VALUE_UNAVAILABLE;
}

function systemSummary() {
    let userName = T.VALUE_UNAVAILABLE;
    let hostName = T.VALUE_UNAVAILABLE;
    try {
        userName = GLib.get_user_name() || T.VALUE_UNAVAILABLE;
    } catch (e) {
        // keep the unavailable value
    }
    try {
        hostName = GLib.get_host_name() || T.VALUE_UNAVAILABLE;
    } catch (e) {
        // keep the unavailable value
    }

    return [
        [T.SUMMARY_OS, osPrettyName()],
        [T.SUMMARY_HOST, hostName],
        [T.SUMMARY_USER, userName],
        [T.SUMMARY_SESSION, T.SUMMARY_SESSION_VALUE],
        [T.SUMMARY_LANG, LANG_CODE || T.VALUE_UNAVAILABLE],
        [T.SUMMARY_CPU, cpuModel()],
        [T.SUMMARY_MEMORY, memoryInfo()],
        [T.SUMMARY_DISK, diskUsage()],
        [T.SUMMARY_UPTIME, formatUptime()],
    ];
}

// Embedded default shortcuts. These are deliberately not read from the user
// configuration; the Shortcuts page notes that the values are defaults.
const SHORTCUTS = {
    APP_MENU: 'Super+D',
    TERMINAL: 'Super+Enter',
    FILE_MANAGER: 'Super+Shift+Enter',
    BROWSER: 'Super+Ctrl+Enter',
    CLOSE_WINDOW: 'Super+Shift+Q',
    WORKSPACE: 'Super+1…0',
    SCREENSHOT: 'Print',
    SCREEN_RECORD: 'Super+Ctrl+R',
    LOCK: 'Super+Esc',
    POWER_MENU: 'Super+Ctrl+P',
    NOTIFICATION_PANEL: 'Super+Ctrl+N',
    SOFTWARE: 'Super+Ctrl+I',
    CLIPBOARD: 'Super+Ctrl+V',
    USER_MENU: 'Super+Ctrl+U',
    SYSTEM_MENU: 'Super+Ctrl+S',
    PINNED: 'Super+Ctrl+1…0',
    SWITCH_WINDOW: 'Super+Tab',
    MOVE_WORKSPACE: 'Super+Shift+1…0',
};

const SHORTCUT_ROWS = [
    ['SHORTCUT_CLOSE_WINDOW', SHORTCUTS.CLOSE_WINDOW, 0xF0156],
    ['SHORTCUT_LOCK', SHORTCUTS.LOCK, 0xF033E],
    ['SHORTCUT_NOTIFICATION_PANEL', SHORTCUTS.NOTIFICATION_PANEL, 0xF009A],
    ['SHORTCUT_CLIPBOARD', SHORTCUTS.CLIPBOARD, 0xF0147],
    ['SHORTCUT_TERMINAL', SHORTCUTS.TERMINAL, 0xF018D],
    ['SHORTCUT_FILE_MANAGER', SHORTCUTS.FILE_MANAGER, 0xF024B],
    ['SHORTCUT_BROWSER', SHORTCUTS.BROWSER, 0xF059F],
    ['SHORTCUT_SCREENSHOT', SHORTCUTS.SCREENSHOT, 0xF02E9],
    ['SHORTCUT_SCREEN_RECORD', SHORTCUTS.SCREEN_RECORD, 0xF0EC2],
];

const PAGES = ['welcome', 'waybar', 'shortcuts', 'tools', 'summary'];

function cp(code) {
    return String.fromCodePoint(code);
}

function makeLabel(text, className = null, wrap = true) {
    const label = new Gtk.Label();
    label.set_label(text);
    label.set_xalign(0);
    label.set_wrap(wrap);
    label.set_selectable(false);
    if (className)
        label.add_css_class(className);
    return label;
}

function makeLogo(size) {
    let image;
    if (GLib.file_test(LOGO_PATH, GLib.FileTest.EXISTS)) {
        try {
            image = Gtk.Image.new_from_file(LOGO_PATH);
        } catch (e) {
            image = null;
        }
    }
    if (!image)
        image = Gtk.Image.new_from_icon_name('kayra');
    image.set_pixel_size(size);
    return image;
}

function installCss() {
    const provider = new Gtk.CssProvider();
    provider.load_from_data(`
        .welcome-card {
            padding: 16px;
        }
        .page-title {
            font-size: 28px;
            font-weight: 800;
        }
        .page-greeting {
            font-size: 21px;
            font-weight: 600;
        }
        .welcome-intro {
            font-size: 18px;
        }
        .page-intro {
            font-size: 16px;
        }
        .section-title {
            font-size: 20px;
            font-weight: 700;
        }
        .card-title {
            font-size: 18px;
            font-weight: 700;
        }
        .card-text {
            font-size: 15px;
        }
        .secondary-text {
            font-size: 14px;
            opacity: 0.65;
        }
        .nav-label {
            font-size: 15px;
        }
        .kayra-icon {
            font-family: "Symbols Nerd Font Mono";
            font-size: 26px;
        }
        .shortcut-text {
            color: @accent_color;
            font-size: 18px;
            font-weight: 700;
        }
    `, -1);
    Gtk.StyleContext.add_provider_for_display(
        Gdk.Display.get_default(),
        provider,
        Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
}

function card(iconGlyph, titleText, lines) {
    const box = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 6,
    });
    box.add_css_class('card');
    box.add_css_class('welcome-card');

    const header = new Gtk.Box({
        orientation: Gtk.Orientation.HORIZONTAL,
        spacing: 10,
    });
    if (iconGlyph) {
        const icon = makeLabel(iconGlyph, 'kayra-icon', false);
        icon.set_valign(Gtk.Align.CENTER);
        header.append(icon);
    }
    const title = makeLabel(titleText, 'card-title', false);
    title.set_wrap(true);
    title.set_hexpand(true);
    header.append(title);
    box.append(header);

    appendCardLines(box, lines);
    return box;
}

function appendCardLines(box, lines, defaultClass = 'card-text') {
    for (const line of lines) {
        if (!line)
            continue;
        if (typeof line === 'string') {
            box.append(makeLabel(line, defaultClass));
        } else if (line.widget) {
            box.append(line.widget);
        } else if (line.grid) {
            const grid = new Gtk.Grid({
                column_homogeneous: true,
                column_spacing: 12,
                row_spacing: 10,
                hexpand: true,
            });
            const columns = line.columns || 4;
            line.grid.forEach((item, index) => {
                const cell = new Gtk.Box({
                    orientation: Gtk.Orientation.VERTICAL,
                    spacing: 2,
                    hexpand: true,
                });
                cell.append(makeLabel(item.label, 'card-title'));
                cell.append(makeLabel(
                    item.shortcut, 'shortcut-text', false));
                grid.attach(
                    cell, index % columns, Math.floor(index / columns), 1, 1);
            });
            box.append(grid);
        } else {
            box.append(makeLabel(line.text, line.class || defaultClass));
        }
    }
}

function subCard(lines) {
    const box = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 6,
    });
    box.add_css_class('card');
    box.add_css_class('welcome-card');
    appendCardLines(box, lines);
    return box;
}

function splitCard(iconGlyph, titleText, infoLines, actionLines, footerLines = []) {
    const box = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 10,
    });
    box.add_css_class('card');
    box.add_css_class('welcome-card');

    const header = new Gtk.Box({
        orientation: Gtk.Orientation.HORIZONTAL,
        spacing: 10,
    });
    if (iconGlyph) {
        const icon = makeLabel(iconGlyph, 'kayra-icon', false);
        icon.set_valign(Gtk.Align.CENTER);
        header.append(icon);
    }
    const title = makeLabel(titleText, 'card-title', false);
    title.set_wrap(true);
    title.set_hexpand(true);
    header.append(title);
    box.append(header);

    const columns = new Gtk.Grid({
        column_homogeneous: true,
        column_spacing: 16,
        hexpand: true,
    });

    const info = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 6,
        hexpand: true,
    });
    appendCardLines(info, infoLines);

    const actions = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 6,
        hexpand: true,
    });
    appendCardLines(actions, actionLines);

    columns.attach(info, 0, 0, 1, 1);
    columns.attach(actions, 1, 0, 1, 1);
    box.append(columns);

    if (footerLines.length > 0) {
        box.append(new Gtk.Separator({
            orientation: Gtk.Orientation.HORIZONTAL,
        }));
        appendCardLines(box, footerLines);
    }

    return box;
}

function makeCardGrid(entries, columns = 2) {
    const grid = new Gtk.Grid({
        column_homogeneous: true,
        column_spacing: 12,
        row_spacing: 12,
        hexpand: true,
    });

    let col = 0;
    let row = 0;

    function attach(widget, colIndex, rowIndex, width) {
        widget.set_hexpand(true);
        widget.set_vexpand(true);
        grid.attach(widget, colIndex, rowIndex, width, 1);
    }

    for (const entry of entries) {
        const isWide = !!(entry && entry.wide);
        const widget = isWide ? entry.widget : entry;

        if (isWide) {
            if (col !== 0) {
                col = 0;
                row++;
            }
            attach(widget, 0, row, columns);
            row++;
            continue;
        }

        attach(widget, col, row, 1);
        col++;
        if (col === columns) {
            col = 0;
            row++;
        }
    }

    return grid;
}

function pageBox() {
    const box = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 14,
    });
    box.set_margin_top(28);
    box.set_margin_bottom(28);
    box.set_margin_start(32);
    box.set_margin_end(32);
    return box;
}

function scrollPage(box) {
    const scrolled = new Gtk.ScrolledWindow();
    scrolled.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC);
    scrolled.set_child(box);
    return scrolled;
}

function shortcutLine(combo) {
    return {
        text: combo,
        class: 'shortcut-text',
    };
}

function buildWelcomePage() {
    const box = pageBox();

    const logo = makeLogo(180);
    logo.set_halign(Gtk.Align.CENTER);
    box.append(logo);

    const title = makeLabel(T.APP_TITLE, 'page-title', false);
    title.set_halign(Gtk.Align.CENTER);
    box.append(title);

    const greeting = makeLabel(
        fmt(T.WELCOME_GREETING, {USER: GLib.get_user_name() || ''}),
        'page-greeting');
    greeting.set_halign(Gtk.Align.CENTER);
    box.append(greeting);

    box.append(makeLabel(T.WELCOME_INTRO, 'welcome-intro'));
    box.append(makeLabel(T.WELCOME_DESKTOP_INTRO, 'section-title'));

    box.append(makeCardGrid([
        {
            wide: true,
            widget: card(null, T.SWAY_NAME, [
                T.SWAY_DESC,
                {
                    widget: subCard([
                        {
                            grid: [
                                {
                                    label: T.SWAY_SWITCH_WINDOW,
                                    shortcut: SHORTCUTS.SWITCH_WINDOW,
                                },
                                {
                                    label: T.SWAY_SWITCH_WORKSPACE,
                                    shortcut: SHORTCUTS.WORKSPACE,
                                },
                                {
                                    label: T.SWAY_MOVE_WORKSPACE,
                                    shortcut: SHORTCUTS.MOVE_WORKSPACE,
                                },
                                {
                                    label: T.SWAY_CLOSE_WINDOW,
                                    shortcut: SHORTCUTS.CLOSE_WINDOW,
                                },
                            ],
                        },
                        {text: T.SWAY_PRACTICE, class: 'secondary-text'},
                    ]),
                },
            ]),
        },
        card(null, T.WAYBAR_NAME, [T.WAYBAR_DESCRIPTION]),
        card(null, T.FUZZEL_NAME, [
            T.FUZZEL_DESCRIPTION,
            {
                text: T.SEARCH_BOX_TEXT,
                class: 'shortcut-text',
            },
        ]),
    ]));

    box.append(makeLabel(T.WELCOME_HINT, 'secondary-text'));
    return scrollPage(box);
}

function waybarColumn(titleText, cards) {
    const column = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 12,
        hexpand: true,
    });
    column.set_valign(Gtk.Align.START);
    column.append(makeLabel(titleText, 'section-title', false));
    for (const cardWidget of cards) {
        cardWidget.set_hexpand(true);
        column.append(cardWidget);
    }
    return column;
}

function buildWaybarPage() {
    const box = pageBox();

    box.append(makeLabel(T.WAYBAR_TITLE, 'page-title', false));

    const columns = new Gtk.Grid({
        column_homogeneous: true,
        column_spacing: 16,
        hexpand: true,
    });

    const leftColumn = waybarColumn(T.LEFT_TITLE, [
        splitCard(cp(0xF003B), T.APP_MENU_TITLE, [
            shortcutLine(SHORTCUTS.APP_MENU),
            T.APP_MENU_FUNC,
        ], [
            {
                text: `${SHORTCUTS.SOFTWARE} / ${T.APP_MENU_RIGHT}`,
                class: 'shortcut-text',
            },
            T.APP_MENU_SOFTWARE,
        ]),
        splitCard(cp(0xF03D5), T.PACKAGE_TITLE, [
            T.PACKAGE_FUNC,
        ], []),
        splitCard(null, T.WORKSPACES_TITLE, [
            T.WORKSPACES_FUNC,
        ], [
            shortcutLine(SHORTCUTS.WORKSPACE),
        ]),
        splitCard(cp(0xF0403), T.PINNED_TITLE, [
            {text: T.PINNED_LEFT, class: 'shortcut-text'},
            T.PINNED_FUNC,
        ], [
            {text: T.PINNED_REMOVE, class: 'shortcut-text'},
            T.PINNED_RIGHT_TEXT,
        ], [
            {text: SHORTCUTS.PINNED, class: 'shortcut-text'},
            {text: T.PINNED_LIMIT, class: 'secondary-text'},
        ]),
    ]);

    const rightColumn = waybarColumn(T.RIGHT_TITLE, [
        splitCard(cp(0xF0009), T.USER_MENU_TITLE, [
            T.USER_MENU_FUNC,
        ], [
            shortcutLine(SHORTCUTS.USER_MENU),
        ]),
        splitCard(cp(0xF0493), T.SYSTEM_MENU_TITLE, [
            T.SYSTEM_MENU_FUNC,
        ], [
            shortcutLine(SHORTCUTS.SYSTEM_MENU),
        ]),
        splitCard(cp(0xF0425), T.POWER_MENU_TITLE, [
            T.POWER_MENU_FUNC,
        ], [
            shortcutLine(SHORTCUTS.POWER_MENU),
        ]),
    ]);

    columns.attach(leftColumn, 0, 0, 1, 1);
    columns.attach(rightColumn, 1, 0, 1, 1);
    box.append(columns);

    return scrollPage(box);
}

function buildShortcutsPage() {
    const box = pageBox();

    box.append(makeLabel(T.SHORTCUTS_TITLE, 'page-title', false));

    const shortcutCards = [];
    for (const [labelKey, combo, iconCode] of SHORTCUT_ROWS) {
        const shortcutCard = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL,
            spacing: 6,
        });
        shortcutCard.add_css_class('card');
        shortcutCard.add_css_class('welcome-card');

        const top = new Gtk.Box({
            orientation: Gtk.Orientation.HORIZONTAL,
            spacing: 10,
        });

        const icon = makeLabel(cp(iconCode), 'kayra-icon', false);
        icon.set_valign(Gtk.Align.CENTER);
        top.append(icon);

        const name = makeLabel(T[labelKey], 'card-title');
        name.set_hexpand(true);
        name.set_valign(Gtk.Align.CENTER);
        top.append(name);
        shortcutCard.append(top);

        const comboLabel = makeLabel(combo, 'shortcut-text', false);
        shortcutCard.append(comboLabel);

        shortcutCards.push(shortcutCard);
    }
    box.append(makeCardGrid(shortcutCards, 3));

    box.append(makeLabel(T.SHORTCUTS_DEFAULT_NOTE, 'secondary-text'));
    box.append(makeLabel(T.SHORTCUTS_MGMT_TITLE, 'section-title', false));
    box.append(makeLabel(T.SHORTCUTS_MGMT_TEXT, 'card-text'));

    return scrollPage(box);
}

function buildToolsPage() {
    const box = pageBox();

    box.append(makeLabel(T.TOOLS_TITLE, 'page-title', false));
    box.append(makeLabel(T.TOOLS_INTRO, 'page-intro'));

    box.append(makeCardGrid([
        card(cp(0xF06A9), T.ACTIONS_TITLE, [
            T.ACTIONS_1,
            {text: T.ACTIONS_2, class: 'secondary-text'},
            {text: T.ACTIONS_3, class: 'secondary-text'},
        ]),
        card(cp(0xF0AE7), T.ENV_TITLE, [
            T.ENV_1,
            {text: T.ENV_2, class: 'secondary-text'},
        ]),
        card(cp(0xF0FB0), T.HARDWARE_TITLE, [
            T.HARDWARE_1,
            {text: T.HARDWARE_2, class: 'secondary-text'},
        ]),
        card(cp(0xF0493), T.SERVICES_TITLE, [
            T.SERVICES_1,
        ]),
    ]));

    return scrollPage(box);
}

function infoRow(name, value) {
    const row = new Gtk.Box({
        orientation: Gtk.Orientation.HORIZONTAL,
        spacing: 16,
    });
    const nameLabel = makeLabel(name, 'card-text', false);
    nameLabel.set_size_request(220, -1);
    const valueLabel = makeLabel(
        value || T.VALUE_UNAVAILABLE, 'secondary-text');
    valueLabel.set_hexpand(true);
    row.append(nameLabel);
    row.append(valueLabel);
    return row;
}

function buildSummaryPage() {
    const box = pageBox();

    box.append(makeLabel(T.SUMMARY_TITLE, 'page-title', false));

    const details = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 10,
    });
    details.add_css_class('card');
    details.add_css_class('welcome-card');

    for (const [name, value] of systemSummary())
        details.append(infoRow(name, value));

    box.append(details);
    box.append(makeLabel(T.SUMMARY_OUTRO, 'section-title'));

    return scrollPage(box);
}

function clearMarker() {
    try {
        const marker = Gio.File.new_for_path(MARKER);
        if (marker.query_exists(null))
            marker.delete(null);
    } catch (e) {
        // Removing the marker is best effort; leaving it only repeats the guide.
    }
}

function buildWindow(app) {
    const window = new Adw.ApplicationWindow({
        application: app,
        title: T.APP_TITLE,
        default_width: 1000,
        default_height: 720,
    });
    window.set_icon_name('kayra');

    const toolbar = new Adw.ToolbarView();
    const header = new Adw.HeaderBar();
    header.set_title_widget(makeLabel(T.APP_TITLE, 'card-title', false));
    toolbar.add_top_bar(header);

    const root = new Gtk.Box({
        orientation: Gtk.Orientation.HORIZONTAL,
        hexpand: true,
        vexpand: true,
    });

    const sidebar = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        spacing: 12,
    });
    sidebar.set_size_request(230, -1);
    sidebar.set_margin_top(20);
    sidebar.set_margin_bottom(20);
    sidebar.set_margin_start(16);
    sidebar.set_margin_end(8);

    const sidebarLogo = makeLogo(104);
    sidebarLogo.set_halign(Gtk.Align.CENTER);
    sidebar.append(sidebarLogo);

    const listbox = new Gtk.ListBox();
    listbox.set_selection_mode(Gtk.SelectionMode.SINGLE);
    listbox.add_css_class('navigation-sidebar');
    sidebar.append(listbox);

    const navLabels = [
        T.NAV_WELCOME,
        T.NAV_WAYBAR,
        T.NAV_SHORTCUTS,
        T.NAV_TOOLS,
        T.NAV_SUMMARY,
    ];
    const rows = [];
    for (const labelText of navLabels) {
        const row = new Gtk.ListBoxRow();
        const label = makeLabel(labelText, 'nav-label', false);
        label.set_margin_top(10);
        label.set_margin_bottom(10);
        label.set_margin_start(12);
        label.set_margin_end(12);
        row.set_child(label);
        listbox.append(row);
        rows.push(row);
    }

    const content = new Gtk.Box({
        orientation: Gtk.Orientation.VERTICAL,
        hexpand: true,
        vexpand: true,
    });

    const stack = new Gtk.Stack();
    stack.set_transition_type(Gtk.StackTransitionType.CROSSFADE);
    stack.set_hexpand(true);
    stack.set_vexpand(true);
    stack.add_named(buildWelcomePage(), 'welcome');
    stack.add_named(buildWaybarPage(), 'waybar');
    stack.add_named(buildShortcutsPage(), 'shortcuts');
    stack.add_named(buildToolsPage(), 'tools');
    stack.add_named(buildSummaryPage(), 'summary');
    content.append(stack);

    content.append(new Gtk.Separator({
        orientation: Gtk.Orientation.HORIZONTAL,
    }));

    const navBar = new Gtk.Box({
        orientation: Gtk.Orientation.HORIZONTAL,
        spacing: 8,
    });
    navBar.set_margin_top(12);
    navBar.set_margin_bottom(12);
    navBar.set_margin_start(24);
    navBar.set_margin_end(24);

    const backButton = Gtk.Button.new_with_label(T.BUTTON_BACK);
    const nextButton = Gtk.Button.new_with_label(T.BUTTON_NEXT);
    nextButton.add_css_class('suggested-action');
    const actionButton = Gtk.Button.new_with_label(
        FIRST_LOGIN ? T.BUTTON_START : T.BUTTON_CLOSE);
    actionButton.add_css_class('suggested-action');

    navBar.append(backButton);
    const spacer = new Gtk.Box();
    spacer.set_hexpand(true);
    navBar.append(spacer);
    navBar.append(nextButton);
    navBar.append(actionButton);
    content.append(navBar);

    root.append(sidebar);
    root.append(new Gtk.Separator({
        orientation: Gtk.Orientation.VERTICAL,
    }));
    root.append(content);
    toolbar.set_content(root);
    window.set_content(toolbar);

    let current = 0;
    let updating = false;

    function updateButtons() {
        backButton.set_sensitive(current > 0);
        nextButton.set_visible(current < PAGES.length - 1);
        actionButton.set_visible(current === PAGES.length - 1);
        actionButton.set_label(
            FIRST_LOGIN ? T.BUTTON_START : T.BUTTON_CLOSE);
    }

    function setPage(index) {
        if (index < 0 || index >= PAGES.length)
            return;
        current = index;
        stack.set_visible_child_name(PAGES[index]);
        updating = true;
        listbox.select_row(rows[index]);
        updating = false;
        updateButtons();
    }

    listbox.connect('row-selected', (box, row) => {
        if (updating || !row)
            return;
        const index = rows.indexOf(row);
        if (index >= 0)
            setPage(index);
    });

    backButton.connect('clicked', () => setPage(current - 1));
    nextButton.connect('clicked', () => setPage(current + 1));
    actionButton.connect('clicked', () => window.close());

    const keyController = new Gtk.EventControllerKey();
    keyController.connect('key-pressed', (controller, keyval) => {
        if (keyval === Gdk.KEY_Escape) {
            window.close();
            return true;
        }
        return false;
    });
    window.add_controller(keyController);

    setPage(0);
    return window;
}

const app = new Adw.Application({
    application_id: APP_ID,
    flags: Gio.ApplicationFlags.FLAGS_NONE,
});

let mainWindow = null;
let cssInstalled = false;

app.connect('activate', () => {
    if (mainWindow) {
        mainWindow.present();
        return;
    }

    if (!cssInstalled) {
        installCss();
        cssInstalled = true;
    }

    mainWindow = buildWindow(app);
    mainWindow.connect('close-request', () => {
        clearMarker();
        return false;
    });
    mainWindow.present();
});

app.run([GLib.get_prgname()]);
