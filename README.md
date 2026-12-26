# 🧩 Omaplug

**A small tool for managing your Omarchy plugins.**

[![Marketplace](https://img.shields.io/badge/Omarchy_Marketplace-listed-blue)](https://plugins.omarchy.org/plugin.html?id=io.github.fross100.omaplug) [![Verified](https://img.shields.io/badge/Automated_Security_Baseline-verified-brightgreen)](https://github.com/omacom/omarchy-plugin-marketplace/blob/main/SECURITY.md#automated-security-baseline) [![hearts](https://stats.ussego.com/api/badges/hearts/io.github.fross100.omaplug.svg)](https://stats.ussego.com/plugins/io.github.fross100.omaplug) [![views](https://stats.ussego.com/api/badges/views/io.github.fross100.omaplug.svg)](https://stats.ussego.com/plugins/io.github.fross100.omaplug) [![copies](https://stats.ussego.com/api/badges/copies/io.github.fross100.omaplug.svg)](https://stats.ussego.com/plugins/io.github.fross100.omaplug)

Access it right from the Omarchy bar — it gives you a centralized place to view and organize the plugins you have installed. Here are a few things you can use it for:

- Easily turn individual plugins on or off as needed.
- Check for available updates and update them individually — or all at once.
- Remove plugins individually, or several in one go.
- Jump straight to each plugin's repo, or browse the [Omarchy marketplace](https://plugins.omarchy.org).

Omaplug is listed on the marketplace: [plugins.omarchy.org/plugin.html?id=io.github.fross100.omaplug](https://plugins.omarchy.org/plugin.html?id=io.github.fross100.omaplug)

## Screenshots

![Omaplug preview](preview/preview.png)

<table>
  <tr>
    <td align="center"><img src="preview/preview_main.png" alt="Main plugin list" width="280"/></td>
    <td align="center"><img src="preview/preview_check-update.png" alt="Checking for updates" width="280"/></td>
    <td align="center"><img src="preview/preview_add.png" alt="Installing a plugin" width="280"/></td>
  </tr>
  <tr>
    <td align="center">Plugin list</td>
    <td align="center">Checking for updates</td>
    <td align="center">Install dialog</td>
  </tr>
  <tr>
    <td align="center"><img src="preview/plugin-review.png" alt="Plugin review" width="280"/></td>
    <td align="center"><img src="preview/preview_settings.png" alt="Settings page" width="280"/></td>
    <td align="center"><img src="preview/preview_layout.png" alt="Bar layout page" width="280"/></td>
  </tr>
  <tr>
    <td align="center">Plugin install review</td>
    <td align="center">Settings</td>
    <td align="center">Bar layout</td>
  </tr>
  <tr>
    <td align="center"><img src="preview/preview_action.png" alt="Row action menu" width="280"/></td>
    <td align="center"><img src="preview/preview_shortcut.png" alt="Keyboard shortcut dialog" width="280"/></td>
    <td></td>
  </tr>
  <tr>
    <td align="center">Row action menu</td>
    <td align="center">Keyboard shortcuts</td>
    <td></td>
  </tr>
</table>

## What it can do

- **🔌 Enable / disable** — every discovered plugin (Omarchy's own and third-party) gets a simple toggle. Flipping it goes through the same registry the `omarchy plugin enable/disable` command uses, so what you see here is always what's really running.
- **🔄 Check for updates** — scans every installed third-party plugin and distinguishes clean updates from local plugins, symlinked development plugins, local changes, and genuine fetch errors.
- **⬆️ Update (or update everything)** — apply one update, or finish every proven-safe pending update from a single click, even while Omarchy reloads changed plugins.
- **🛡️ Review before installing** — inspect a plugin's icon, name, version, description, source, and marketplace status before installation.
- **⚙️ Configure updates and launcher access** — choose automatic update checks, bulk-update scope, and whether Omaplug appears in the Omarchy Apps menu.
- **⌨️ Set plugin shortcuts** — assign per-plugin keyboard shortcuts with live conflict checking.
- **📊 See clear plugin status** — distinguish Verified, Unverified, Update Unverified, and unlisted plugins.
- **↔️ Arrange the bar** — reorder bar plugins and access their actions from a clearer management layout.
- **➕ Install** — paste a git repo URL and add a plugin in one step. It'll warn you first that plugins run as unsandboxed code, because honesty is the default here.
- **🗑️ Remove** — third-party plugins only. Trash one, or enter Select mode to check several and remove them all at once (with a confirmation, no accidents).
- **🔗 Source link** — every git-managed plugin gets a `SOURCE` button that jumps straight to its repo page.
- **🔍 Search & filter** — narrow the list to Omarchy plugins, third-party plugins, or search by name, description, ID, author, or kind.
- **♻️ Restart shell** — if a plugin ever acts up from stale compiled code, one button clears the QML cache and restarts the shell so everything reloads fresh.

## Bar plugin folder

Open Omaplug from the bar and choose **Arrange bar layout**. Drag any bar widget into the **Plugin Folder** column to move its icon into the dropdown at the right end of the bar. Its panel and service, if present, stay available to launchers and shortcuts. Drag it back to a bar section to restore its standalone icon. The dropdown itself requires a bar implementation that reads `bar.pluginFolder.widgets` from `shell.json`. If a widget moved there with an older Omaplug release stopped opening, move it back to the bar and then into the folder again.

## Fork attribution

Forks that keep their own repository URL can still credit the upstream project. Add an optional `basedOn` object to the plugin's `manifest.json`:

```json
"author": "Mystical89",
"basedOn": {
  "author": "AlexMedela",
  "url": "https://github.com/AlexMedela/simple-sysstats"
}
```

The row then reads `by Mystical89 ↗ · based on AlexMedela ↗`: the first link opens the fork owner on GitHub, the second opens the upstream repository. `basedOn.url` is only linkified when it is an `https://github.com/<owner>/<repo>` URL. Without `basedOn`, the row is unchanged.

## Plugin icons

A plugin can choose its own icon in Omaplug's lists. Add an optional `icon` to its `manifest.json`, either one Nerd Font glyph or an `.svg` / `.png` inside the plugin folder:

```json
"icon": ""
```

```json
"icon": "assets/logo.svg"
```

Without `icon`, Omaplug uses the first of `icon.svg`, `icon.png`, `assets/icon.svg` or `assets/icon.png` it finds in the plugin folder. An image must stay inside the plugin folder and be at most 256 KiB. Plugins with neither keep Omaplug's built-in icon or their initial.

## Install

```bash
omarchy plugin add https://github.com/fross100/omaplug --enable
```

## Upgrading from the old `omaplug` ID

Marketplace IDs are permanent, and the previous `omaplug` ID was retired. This release uses `io.github.fross100.omaplug`. An existing install keeps working, but the marketplace no longer updates it, and updating in place leaves the plugin folder under its old name while the manifest id changes.

Omaplug migrates this automatically once it is running: when the plugin folder name differs from its manifest id, it renames the folder, keeps the widget's bar placement and settings, updates the optional menu action, and reloads the shell. Until the folder is renamed, update results still attach to the installed plugin using its folder name.

If the widget cannot load because `shell.json` still points at the old ID, run the included migration once manually:

```bash
python3 ~/.config/omarchy/plugins/omaplug/migrate-relist.py
```

For a different relisted ID, pass `--from <old-folder-id> --to <manifest-id>`. If you prefer not to use the script, remove the old plugin first and install again:

```bash
omarchy plugin remove omaplug
omarchy plugin add https://github.com/fross100/omaplug --enable
```

New installs need no migration.

## Settings

Click the gear to the right of Install. **Show Plugin Manager in Omarchy menu** adds a searchable menu entry when switched on, and removes it when switched off. It is off by default and preserves your other menu entries and comments. Omaplug must remain enabled and available on the bar for this shortcut to open its popup.

Settings also provides the automatic update check switch and interval.

**Update scope** controls bulk updates: **Verified only**, **Verified + Update Unverified**, or **All plugins** (the default). The bulk-update button changes its label to match. Individual updates remain available regardless of the scope. For a repository containing several plugins, all must match the selected scope for a bulk update.

## Plugin keyboard shortcuts

Choose **Keyboard shortcut** from a plugin's **⋮** menu, then press your desired combination, such as `Super + Ctrl + Alt + P`. Omaplug checks live Hyprland bindings and saves automatically if the combination is free. If it is taken, the existing shortcut stays unchanged and you can press another combination. **Remove shortcut** removes only that plugin's Omaplug-managed binding. **Done** or Escape closes the recorder.

This editor uses Omarchy's `~/.config/hypr/bindings.lua`, preserves existing bindings, and reloads Hyprland after a change. It refuses conflicting or unresolved physical-key combinations. **Test** summons the plugin from the recorder to check it opens. Plugins must remain enabled; bar widgets must stay on the bar and expose a working popup. Hiding bar icons is not part of this feature.

## Update

Update Omaplug with Omarchy's plugin command:

```bash
omarchy plugin update io.github.fross100.omaplug
```

Review the changes when prompted, then confirm the update. To accept it automatically, add `--yes`:

```bash
omarchy plugin update io.github.fross100.omaplug --yes
```

## Remove

If you enabled the menu shortcut, first turn off **Settings → Show Plugin Manager in Omarchy menu**.
Remove any keyboard shortcuts assigned through Omaplug before uninstalling their plugins.

```bash
omarchy plugin remove io.github.fross100.omaplug
```

## Remove manually

No terminal? No problem — or maybe you just like doing things the hands-on way. Here's how to remove it by hand:

1. Delete the plugin folder:

```bash
rm -rf ~/.config/omarchy/plugins/io.github.fross100.omaplug
```

2. Remove the `"id": "io.github.fross100.omaplug"` entry from the bar layout in `~/.config/omarchy/shell.json`.

3. Restart the shell to apply:

```bash
omarchy-restart-shell
```

## Requirements

- Omarchy 4.x
- Quickshell
- `git`, `jq`, `python3`, and the `omarchy` CLI
- Standard coreutils (`setsid`, `nohup`, `timeout`, `sed`)

## License

[MIT](LICENSE) © 2026 Fross
