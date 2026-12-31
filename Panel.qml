pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "panel/Presentation.js" as Presentation
import "panel/dialogs" as Dialogs
import "panel/layout" as Arrange
import "panel/plugin" as Plugin
import "panel/shortcuts" as Shortcuts
import "panel/updates" as Updates
import "panel/settings" as Settings

// Plugin manager popup: lists every discovered plugin (first-party omarchy +
// third-party) with an enable/disable switch. The list is read from the
// `omarchy plugin list --json`, the same public source used by Omarchy's
// plugin command. Actions go back through the matching CLI commands.
Panel {
  id: root
  moduleName: "io.github.fross100.omaplug"
  ipcTarget: "io.github.fross100.omaplug"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family
  // Overlays cover the popup's own card, so they match the popup background.
  readonly property color panelBackground: Commons.Color.popups.background
  readonly property string pluginVersion: {
    for (var i = 0; i < root.pluginRows.length; i++) {
      if (String(root.pluginRows[i].id || "") === root.moduleName)
        return String(root.pluginRows[i].version || "unknown")
    }
    return "unknown"
  }

  // ------------------------------------------------------------------ plugins

  property var pluginRows: []
  property var nestedWidgetIds: ({})
  property Process pluginConfigProcess: Process {
    onExited: function(exitCode) {
      if (exitCode === 0) root.applyPluginConfig(pluginConfigStdout.text)
      root.runQueuedRefresh()
    }
    stdout: StdioCollector { id: pluginConfigStdout; waitForEnd: true }
  }
  property Process pluginListProcess: Process {
    onExited: function(exitCode) {
      if (exitCode === 0) root.applyPluginList(pluginListStdout.text)
      else root.pluginRows = []
      root.runQueuedRefresh()
    }
    stdout: StdioCollector {
      id: pluginListStdout
      waitForEnd: true
    }
  }
  property Process pluginToggleProcess: Process {
    onExited: function(exitCode) {
      if (exitCode !== 0) console.warn("Could not change plugin state")
      root.refreshPlugins()
    }
  }
  function clearPluginEvidence() {
    root.pluginCommits = {}
    root.pluginDirty = {}
    root.pluginStatusOk = {}
  }

  property Process pluginManifestProcess: Process {
    onExited: function(exitCode) {
      if (exitCode === 0) {
        var metadata = root.applyPluginMetadata(pluginManifestStdout.text)
        root.queuePluginMigrations(metadata)
      } else {
        root.clearPluginEvidence()
      }
      root.runQueuedRefresh()
    }
    stdout: StdioCollector {
      id: pluginManifestStdout
      waitForEnd: true
    }
  }

  // A relisted plugin can arrive in a folder named by its old id. Until its
  // folder is renamed (and shell.json follows it), the update checker still
  // keys results by folder name, so rows carry that folder too.
  property var migrationTried: ({})
  property var migrationQueue: []
  property bool migrationRunning: false
  readonly property string migrateScriptPath: decodeURIComponent(
    String(Qt.resolvedUrl("migrate-relist.py")).replace(/^file:\/\//, ""))

  function queuePluginMigrations(metadata) {
    if (!metadata || typeof metadata !== "object") return
    var queue = []
    for (var i = 0; i < root.migrationQueue.length; i++) queue.push(root.migrationQueue[i])
    var tried = {}
    for (var key in root.migrationTried) tried[key] = root.migrationTried[key]
    for (var id in metadata) {
      var item = metadata[id]
      if (!item || item.firstParty === true) continue
      var from = String(item.repoKey || "")
      var to = String(item.id || "")
      if (from === "" || to === "" || from === to) continue
      if (/^omarchy\./.test(from) || /^omarchy\./.test(to)) continue
      if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(from)
          || !/^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$/.test(to)) continue
      var migrationKey = from + "\u0000" + to
      if (tried[migrationKey] === true) continue
      tried[migrationKey] = true
      queue.push({ from: from, to: to })
    }
    root.migrationTried = tried
    root.migrationQueue = queue
    root.runNextMigration()
  }

  function runNextMigration() {
    if (root.migrationRunning) return
    var queue = []
    for (var i = 0; i < root.migrationQueue.length; i++) queue.push(root.migrationQueue[i])
    var next = queue.shift()
    if (!next) return
    root.migrationQueue = queue
    root.migrationRunning = true
    pluginMigrateProcess.command = ["python3", root.migrateScriptPath, "--from", next.from, "--to", next.to]
    pluginMigrateProcess.running = true
  }

  property Process pluginMigrateProcess: Process {
    onExited: function(exitCode) {
      root.migrationRunning = false
      if (exitCode !== 0) {
        var detail = String(pluginMigrateStderr.text || "").trim()
        console.warn("Could not migrate plugin folder:", detail)
      }
      root.runNextMigration()
      if (exitCode === 0) root.refreshPlugins()
    }
    stdout: StdioCollector { id: pluginMigrateStdout; waitForEnd: true }
    stderr: StdioCollector { id: pluginMigrateStderr; waitForEnd: true }
  }

  // Git remote URLs, commit and dirty state for git-managed plugins, keyed
  // by folder name. Filled by plugin-metadata.py alongside the manifest data.
  property var pluginRepos: ({})
  property bool refreshQueued: false

  // Marketplace listing info keyed by plugin id: { verified, snapshotCommit,
  // snapshotStatus }. Fetched from the public catalog so rows can show a
  // verification badge and a "View on marketplace" link for listed plugins.
  property var marketplaceMap: ({})
  property bool marketplaceFetching: false
  property bool marketplaceFetchFailed: false
  property bool marketplaceLoaded: false
  property string marketplaceFetchedAt: ""
  property string marketplaceHelperPath: ""

  // Local HEAD commit and dirty state for every git-managed plugin dir,
  // keyed by folder name. Filled by the metadata scan alongside the git
  // remote so rows can compare installed code against the marketplace
  // snapshot and never call a locally modified checkout Verified.
  property var pluginCommits: ({})
  property var pluginDirty: ({})
  property var pluginStatusOk: ({})

  function marketplaceEntry(id) {
    return root.marketplaceMap[String(id)] || null
  }
  // GitHub compare URL from the listing's snapshot-checked commit to the
  // locally installed commit. Only http(s) GitHub remotes are eligible, since
  // this URL goes to the browser.
  function compareUrlFor(sourceKey, fromSha, toSha) {
    return Presentation.compareUrl(root.pluginRepos[sourceKey], fromSha, toSha)
  }
  // "What's new" link for a plugin with an available update: prefer the
  // marketplace release page (release notes), otherwise the GitHub compare
  // from the installed commit to the latest observed upstream commit.
  function whatsNewUrlFor(sourceKey, id) {
    var entry = root.marketplaceEntry(String(id))
    var release = Presentation.releaseUrl(entry && entry.releaseUrl)
    if (release !== "") return release
    var local = root.pluginCommits[String(sourceKey)] || ""
    var upstream = (entry && typeof entry.upstreamCommit === "string") ? entry.upstreamCommit : ""
    return root.compareUrlFor(sourceKey, local, upstream)
  }

  property string searchText: ""
  property int filterMode: 2 // 0 all, 1 omarchy, 2 third-party, 4 adna
  property string filterKind: "" // "" all types, else a kind like bar-widget

  // Kind choices derived from what is actually installed, so the dropdown
  // only offers types the user can really filter by.
  // Canonical Omarchy plugin kinds (Quattro contract). Anything outside this
  // list is grouped under "Other".
  // Canonical Omarchy plugin kinds (Quattro contract) with display labels,
  // in fixed dropdown order. Anything outside this list groups under Other.
  readonly property var knownKinds: [
    { value: "bar-widget", label: "Bar Widget" },
    { value: "panel", label: "Panel" },
    { value: "overlay", label: "Overlay" },
    { value: "menu", label: "Menu" },
    { value: "service", label: "Service" },
    { value: "bar", label: "Bar" }
  ]

  readonly property var kindOptions: {
    var installed = {}
    var hasOther = false
    for (var i = 0; i < root.pluginRows.length; i++) {
      var parts = String(root.pluginRows[i].kinds || "").split(", ")
      for (var j = 0; j < parts.length; j++) {
        var k = parts[j].trim()
        if (k === "") continue
        var canonical = false
        for (var n = 0; n < root.knownKinds.length; n++) {
          if (root.knownKinds[n].value === k) { canonical = true; break }
        }
        if (canonical) installed[k] = true
        else hasOther = true
      }
    }
    var opts = [{ value: "", label: "All types" }]
    for (var m = 0; m < root.knownKinds.length; m++) {
      if (installed[root.knownKinds[m].value] === true)
        opts.push({ value: root.knownKinds[m].value, label: root.knownKinds[m].label })
    }
    if (hasOther) opts.push({ value: "_other", label: "Other" })
    return opts
  }

  function rowMatchesKind(p) {
    if (root.filterKind === "") return true
    var kinds = String(p.kinds || "").split(", ")
    if (root.filterKind === "_other") {
      for (var i = 0; i < kinds.length; i++) {
        var k = kinds[i].trim()
        if (k === "") continue
        var canonical = false
        for (var n = 0; n < root.knownKinds.length; n++) {
          if (root.knownKinds[n].value === k) { canonical = true; break }
        }
        if (!canonical) return true
      }
      return false
    }
    return kinds.indexOf(root.filterKind) !== -1
  }

  // Background auto-check: whether to poll for updates without the panel
  // being opened, and how often. Persisted in this widget's shell.json entry
  // so the choice survives shell restarts and is per-user, not per-checkout.
  // Mirrored verbatim in tests/AutoCheckLogic.qml; keep both copies
  // identical, or auto-check-test.sh's sync guard will fail the build.
  // AUTOCHECK-SETTINGS-BEGIN
  readonly property bool autoCheckEnabled: root.setting("autoCheckUpdates", false) === true
  // real, not int: an int property truncates any fractional hours value
  // (e.g. 0.5) towards zero, which would silently turn into a zero-interval
  // Timer below and spin checkUpdates() in a tight loop.
  readonly property real autoCheckIntervalHours: {
    var hours = Number(root.setting("autoCheckIntervalHours", 6))
    return (isFinite(hours) && hours > 0) ? hours : 6
  }
  // AUTOCHECK-SETTINGS-END

  readonly property string bulkUpdateScope: {
    var scope = root.setting("bulkUpdateScope", "all")
    return ["verified", "pending", "all"].indexOf(scope) >= 0 ? scope : "all"
  }
  readonly property var bulkUpdateKeys: Presentation.bulkUpdateKeys(
    root.updateCheckRows, root.updateStates, root.marketplaceFetchFailed ? ({}) : root.marketplaceMap, root.bulkUpdateScope, root.incomingCommits)
  readonly property string bulkUpdateLabel: root.bulkUpdateScope === "verified"
    ? "Update verified" : root.bulkUpdateScope === "pending" ? "Update verified + pending" : "Update all"

  // ---- "Update All" button (status row, right edge). The glyph renders via
  // iconText so it can spin on its own while checking; the text property
  // below carries no glyph. Scope-aware: label, tooltip, enabled state and
  // action all follow bulkUpdateKeys, which Presentation.bulkUpdateKeys()
  // already filters by bulkUpdateScope. The bulk button on the Updates page
  // is gated on `pendingCount > 0`, so a freshly opened panel that has not
  // checked yet would otherwise show no sign the feature exists at all.
  readonly property bool updateCheckHasRun: Object.keys(root.updateStates).length > 0
  readonly property bool bulkUpdateReady: root.bulkUpdateScope === "all" || !root.marketplaceFetching
  readonly property string updateAllHeaderText: root.updateDetachedRunning ? "Updating\u2026"
    : root.checkingUpdates || !root.bulkUpdateReady ? "Checking\u2026"
    : root.bulkUpdateKeys.length > 0 ? root.bulkUpdateLabel + " (" + root.bulkUpdateKeys.length + ")"
    : root.updateCheckHasRun
      ? (root.pendingUpdateCount > 0 ? "No updates in scope" : "Up to date")
      : "Check for updates"
  readonly property string updateAllHeaderTooltip: root.updateDetachedRunning
    ? "An update run is already in progress"
    : root.checkingUpdates || !root.bulkUpdateReady ? "Checking every installed plugin for updates\u2026"
    : root.bulkUpdateKeys.length > 0
      ? "Update " + root.bulkUpdateKeys.length + " plugin source(s) under the current '" + root.bulkUpdateLabel + "' scope"
      : root.updateCheckHasRun
        ? (root.pendingUpdateCount > root.bulkUpdateKeys.length
          ? "Updates exist outside the current '" + root.bulkUpdateLabel + "' scope"
          : "Every installed plugin is already current")
        : "Check every installed plugin for updates"

  // updateAll() has nothing to act on until a check has populated the bulk
  // keys, so the first press checks and shows the result rather than silently
  // updating a pile of plugins the user has not laid eyes on yet.
  function updateEverything() {
    root.updatesPageOpen = true
    if (root.checkingUpdates || root.updateDetachedRunning) return
    if (root.bulkUpdateKeys.length > 0) root.updateAll()
    else if (!root.updateCheckHasRun) root.checkUpdates()
  }

  function persistAutoCheckSetting(values) {
    if (autoCheckSettingsProcess.running) return
    var key = Object.keys(values)[0]
    autoCheckSettingsProcess.command = ["omarchy", "bar", "set", root.moduleName,
      key, JSON.stringify(values[key]), "--json"]
    autoCheckSettingsProcess.pendingValues = values
    autoCheckSettingsProcess.running = true
  }

  property Process autoCheckSettingsProcess: Process {
    property var pendingValues: ({})
    onExited: function(exitCode) {
      if (exitCode === 0) root.applyAutoCheckSettings(pendingValues)
      else root.updateSummary = "Could not save update settings."
    }
  }

  function applyAutoCheckSettings(values) {
    var entry = { id: root.moduleName }
    for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
    for (var key in values) entry[key] = values[key]

    root.settings = entry
    if (root.hostWidget && "settings" in root.hostWidget) root.hostWidget.settings = entry
  }

  function setAutoCheckEnabled(value) {
    root.persistAutoCheckSetting({ autoCheckUpdates: value === true })
  }

  function setAutoCheckIntervalHours(hours) {
    var value = Number(hours)
    if (!isFinite(value) || value <= 0) return
    root.persistAutoCheckSetting({ autoCheckIntervalHours: value })
  }

  // Update checking state, keyed by the plugin folder name (sourceKey).
  property var updateStates: ({})
  property var updateDetails: ({})
  property var incomingCommits: ({})
  property bool checkingUpdates: false
  property bool updatingAll: false
  property string updateSummary: ""
  property string updatingId: ""
  // Detached update-runner plumbing (from PR #1): the helper survives the
  // plugin reload that a successful update triggers, and the newly loaded
  // panel reconnects to the same job via this runtime status file.
  property string updateHelperPath: ""
  property string updateRunnerPath: ""
  readonly property string runtimeStatePath: String(Qt.resolvedUrl("runtime-state.py")).replace(/^file:\/\//, "")
  // Wraps plugin-state.sh with a lock+cache so the omaplug instance on each
  // monitor's bar doesn't independently re-fetch every plugin's remote when
  // the background timer (not a user click) is what triggered the check.
  property string autoCheckCoordinatorPath: ""
  readonly property string updateStateRoot: {
    var runtime = Quickshell.env("XDG_RUNTIME_DIR")
    return runtime && runtime !== ""
      ? runtime + "/omaplug"
      : (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/omaplug"
  }
  readonly property string updateStatusPath: root.updateStateRoot + "/update.status"
  readonly property int completedUpdateJobMaxAgeSeconds: 300
  property bool updateDetachedRunning: false
  property bool updateAwaitingStart: false
  property string updateExpectedJobId: ""
  property string updateProbePid: ""
  property string updateProbedPid: ""
  // Full-page "check for updates" view (replaces the header inline progress).
  property bool updatesPageOpen: false
  property bool shortcutsPageOpen: false
  property bool settingsPageOpen: false
  property bool menuEntryEnabled: false
  property string menuEntryStatus: ""

  function changeMenuEntry(action) {
    if (menuEntryProcess.running) return
    root.menuEntryStatus = ""
    menuEntryProcess.command = ["python3",
      decodeURIComponent(String(Qt.resolvedUrl("menu-entry.py")).replace(/^file:\/\//, "")), action]
    menuEntryProcess.running = true
  }

  property Process menuEntryProcess: Process {
    stdout: StdioCollector { id: menuEntryOutput; waitForEnd: true }
    stderr: StdioCollector { id: menuEntryError; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.menuEntryStatus = "Could not change menu setting. " + menuEntryError.text.trim()
        return
      }
      try {
        root.menuEntryEnabled = JSON.parse(menuEntryOutput.text).enabled === true
      } catch (error) {
        root.menuEntryStatus = "Could not read the menu setting."
      }
    }
  }
  onSettingsPageOpenChanged: {
    if (root.settingsPageOpen) root.changeMenuEntry("status")
  }
  // Streaming parse state for per-plugin progress.
  property string updateCheckLineBuf: ""
  property int updateCheckProcessed: 0
  property var updateCheckSeen: ({})

  property bool installDialogOpen: false
  property bool installRunning: false
  property bool installFailed: false
  property string installResult: ""
  // Confirm popup shown before running install: makes the disabled-by-default
  // policy explicit. installPendingUrl carries the extracted URL.
  property bool installConfirmOpen: false
  property string installPendingUrl: ""
  property var reviewRepository: ({})
  // Status file for the detached installer. The file is created securely
  // via mktemp (XDG_RUNTIME_DIR) so the helper can truncate it without
  // following an attacker-controlled symlink. The plugin is installed but
  // not enabled by default — user must enable manually after reviewing.
  readonly property string installStatusPath: root.updateStateRoot + "/install.status"
  property bool installDetachedRunning: false

  // Plugin removal state. Each row gets a trash button for a single remove, and
  // a select mode (check list) removes several at once via a sequential queue.
  property var removeSelection: ({})
  property bool removeSelectMode: false
  property string removeSummary: ""
  property string moveSummary: ""
  property var removeQueue: []
  property bool removingPlugin: false
  property bool removeConfirmOpen: false
  property var removePending: []
  // Confirmation before restarting the shell: clears the QML compile cache and
  // relaunches the shell so plugins reload from source (fixes stale compiled
  // plugin QML that a live rescan would keep serving).
  property bool restartConfirmOpen: false
  // Bar-layout board (drag-and-drop ordering across bar sections).
  property bool layoutPageOpen: false
  readonly property var barLayoutSections: root.layoutSections()
  // Right-click context menu on a main-page row.
  property bool rowMenuOpen: false
  property bool shortcutDialogOpen: false
  property bool shortcutCaptureActive: false
  property bool shortcutCaptureWanted: false
  property string shortcutPluginId: ""
  property string shortcutPluginName: ""
  property string shortcutSaved: ""
  property string shortcutResult: ""
  property string shortcutPending: ""
  // Assigned shortcuts keyed by plugin id, read from bindings.lua for the
  // keyboard-shortcut tab and kept current after each dialog action.
  property var pluginShortcuts: ({})
  property bool shortcutsLoading: false
  property string shortcutsError: ""

  function refreshShortcuts() {
    if (root.shortcutListProcess.running) return
    root.shortcutsLoading = true
    root.shortcutsError = ""
    root.shortcutListProcess.command = ["python3",
      decodeURIComponent(String(Qt.resolvedUrl("shortcut.py")).replace(/^file:\/\//, "")),
      "list"]
    root.shortcutListProcess.running = true
  }

  property Process shortcutListProcess: Process {
    stdout: StdioCollector { id: shortcutListOutput; waitForEnd: true }
    onExited: function(exitCode) {
      root.shortcutsLoading = false
      var data = null
      try { data = JSON.parse(String(shortcutListOutput.text || "")) } catch (e) {}
      if (exitCode === 0 && data && data.shortcuts && typeof data.shortcuts === "object") {
        root.pluginShortcuts = data.shortcuts
        root.shortcutsError = ""
        return
      }
      root.shortcutsError = data && data.error
        ? String(data.error) : "Could not read keyboard shortcuts."
    }
  }
  onShortcutsPageOpenChanged: {
    if (root.shortcutsPageOpen) root.refreshShortcuts()
  }
  onShortcutDialogOpenChanged: {
    if (!root.shortcutDialogOpen) {
      root.stopShortcutCapture()
      Qt.callLater(root.restorePageFocus)
    }
  }

  function shortcutScriptPath() {
    return decodeURIComponent(String(Qt.resolvedUrl("shortcut.py")).replace(/^file:\/\//, ""))
  }

  // Enter a Hyprland submap while recording: it suppresses every global
  // binding, including Lua binds that ignore the Wayland shortcuts inhibitor.
  function startShortcutCapture() {
    if (root.shortcutCaptureProcess.running) return
    if (root.shortcutCaptureActive) {
      root.shortcutDialogOpen = true
      root.runShortcutAction("status", "")
      return
    }
    root.shortcutCaptureProcess.action = "start"
    root.shortcutCaptureProcess.command = ["python3", root.shortcutScriptPath(), "capture-start"]
    root.shortcutCaptureProcess.running = true
  }

  function stopShortcutCapture() {
    root.shortcutCaptureWanted = false
    if (root.shortcutCaptureProcess.running || !root.shortcutCaptureActive) return
    root.shortcutCaptureProcess.action = "stop"
    root.shortcutCaptureProcess.command = ["python3", root.shortcutScriptPath(), "capture-stop"]
    root.shortcutCaptureProcess.running = true
  }

  property Process shortcutCaptureProcess: Process {
    property string action: ""
    stdout: StdioCollector { id: shortcutCaptureOutput; waitForEnd: true }
    onExited: function(exitCode) {
      var data = null
      try { data = JSON.parse(String(shortcutCaptureOutput.text || "")) } catch (e) {}
      if (action === "start") {
        root.shortcutCaptureActive = exitCode === 0
        if (exitCode === 0) {
          if (root.shortcutCaptureWanted) {
            root.shortcutDialogOpen = true
            root.runShortcutAction("status", "")
          } else {
            root.stopShortcutCapture()
          }
        } else {
          root.shortcutCaptureWanted = false
          var message = data && data.error ? String(data.error) : "Could not start shortcut capture."
          root.shortcutsError = message
          console.warn("shortcut capture failed:", message)
        }
        return
      }
      root.shortcutCaptureActive = false
      if (root.shortcutCaptureWanted && root.opened) root.startShortcutCapture()
      else root.shortcutCaptureWanted = false
    }
  }

  function restorePageFocus() {
    if (!root.opened) return
    if (root.shortcutsPageOpen) {
      shortcutsPage.focusPage()
      return
    }
    if (root.updatesPageOpen) {
      updatesPage.focusPage()
      return
    }
    if (root.settingsPageOpen) {
      settingsPage.focusPage()
      return
    }
    if (root.layoutPageOpen) {
      layoutPage.focusPage()
      return
    }
    keyCatcher.forceActiveFocus()
  }

  function openShortcut(id, name) {
    if (shortcutProcess.running) return
    root.shortcutPluginId = id
    root.shortcutPluginName = name
    root.shortcutSaved = ""
    root.shortcutResult = ""
    root.shortcutPending = ""
    root.shortcutCaptureWanted = true
    root.startShortcutCapture()
  }

  function runShortcutAction(action, combination) {
    if (shortcutProcess.running) return
    root.shortcutResult = ""
    root.shortcutPending = ""
    shortcutProcess.action = action
    shortcutProcess.command = ["python3", root.shortcutScriptPath(),
      action, root.shortcutPluginId, combination]
    shortcutProcess.running = true
  }

  property Process shortcutProcess: Process {
    property string action: ""
    stdout: StdioCollector { id: shortcutOutput; waitForEnd: true }
    onExited: function(exitCode) {
      try {
        var data = JSON.parse(shortcutOutput.text)
        root.shortcutResult = data.error || data.message || "Shortcut operation failed."
        root.shortcutPending = exitCode === 0 ? (data.pendingShortcut || "") : ""
        if (exitCode === 0) {
          if (action === "status" || action === "save" || action === "replace" || action === "remove") {
            root.shortcutSaved = data.shortcut || ""
            var nextShortcuts = {}
            for (var id in root.pluginShortcuts) nextShortcuts[id] = root.pluginShortcuts[id]
            var saved = typeof data.shortcut === "string" ? data.shortcut : ""
            if (saved !== "") nextShortcuts[root.shortcutPluginId] = saved
            else delete nextShortcuts[root.shortcutPluginId]
            root.pluginShortcuts = nextShortcuts
          }
        }
      } catch (error) {
        root.shortcutResult = "Could not manage the shortcut. Check that Hyprland is running."
      }
    }
  }
  property string rowMenuId: ""
  property var rowMenuPos: ({ x: 0, y: 0 })
  onInstallDialogOpenChanged: {
    if (root.installDialogOpen) {
      root.installRunning = false
      root.installFailed = false
      root.installResult = ""
    } else {
      root.installConfirmOpen = false
      root.installPendingUrl = ""
    }
  }

  property Timer checkWatchdog: Timer {
    interval: 60000
    repeat: false
    onTriggered: {
      console.log("checkWatchdog timeout, process running=", root.updateCheckProcess.running)
      if (!root.checkingUpdates) return
      if (root.updateCheckProcess.running)
        root.updateCheckProcess.signal(15)
      root.checkingUpdates = false
      root.updateSummary = "Check timed out — a repository may be unreachable"
    }
  }

  // Detached install helpers have no live process handle here (setsid/nohup
  // survives the plugin reload that unloads this panel), so a helper that
  // dies mid-install would otherwise leave the dialog stuck on "Installing…"
  // forever. Bound the wait; git clones can be slow, so allow three minutes.
  property Timer installWatchdog: Timer {
    interval: 180000
    repeat: false
    onTriggered: {
      if (!root.installDetachedRunning && !root.installRunning) return
      root.installDetachedRunning = false
      root.installRunning = false
      root.installFailed = true
      root.installResult = "Install timed out"
    }
  }

  // Pull the icon glyph straight from the plugin's live bar widget. Each
  // module slot on the bar holds the instantiated BarWidget, whose button
  // carries the author's `text` glyph. This stays in sync with what the bar
  // actually renders (no hardcoded copy to drift).
  property var _glyphCache: ({})
  function invalidateGlyphCache() { root._glyphCache = {} }

  function liveGlyphFor(id) {
    if (root._glyphCache[id] !== undefined) return root._glyphCache[id]
    var glyph = liveGlyphForUncached(id)
    root._glyphCache[id] = glyph
    return glyph
  }

  function liveGlyphForUncached(id) {
    var bar = root.bar
    if (!bar || !bar.moduleSlots) return ""
    var slots = bar.moduleSlots
    for (var i = 0; i < slots.length; i++) {
      var slot = slots[i]
      if (!slot || slot.moduleName !== id) continue
      var item = slot.activeItem
      if (!item) continue
      var glyph = buttonGlyphIn(item)
      if (glyph) return glyph
    }
    return ""
  }

  // Depth-first walk of a widget's children looking for a bar button
  // (WidgetButton or its BarIconButton subclass, both exposing `text` and
  // `labelVisible`); returns its rendered text glyph.
  function buttonGlyphIn(item) {
    var stack = [item]
    while (stack.length > 0) {
      var node = stack.pop()
      if (!node) continue
      if (typeof node.text === "string" && node.text !== ""
          && (typeof node.slotSize === "number" || typeof node.labelVisible === "boolean")) {
        return node.text
      }
      // QObject::data is not bindable; reading it while iconFor() participates
      // in a Text binding makes Qt warn on every refresh. Bar buttons are
      // visual items, so the bindable visual-child tree is the right scope.
      var children = node.children
      if (children) {
        for (var j = 0; j < children.length; j++) stack.push(children[j])
      }
    }
    return ""
  }

  // A bar-button label can combine an icon with live state (durations,
  // counters, temperatures, etc.). Keep only a leading Nerd Font glyph so
  // that status text never leaks into a fixed-size plugin icon tile.
  function leadingIconGlyph(text) {
    var s = String(text || "")
    if (s.length === 0) return ""

    var first = s.charCodeAt(0)
    if (first >= 0xE000 && first <= 0xF8FF) return s.charAt(0)
    if (first < 0xD800 || first > 0xDBFF || s.length < 2) return ""

    var second = s.charCodeAt(1)
    if (second < 0xDC00 || second > 0xDFFF) return ""
    var codePoint = (first - 0xD800) * 0x400 + second - 0xDC00 + 0x10000
    // Nerd Font's supplementary glyphs are in the Supplementary Private Use
    // Areas (planes 15 and 16). Do not turn arbitrary emoji into row icons.
    return codePoint >= 0xF0000 && codePoint <= 0x10FFFD ? s.substring(0, 2) : ""
  }

  // A plugin's own icon, from its manifest (see plugin-metadata.sh), keyed by
  // id: { glyph, file }. Either may be "".
  property var pluginIcons: ({})

  // The manifest's `icon` is a glyph when it is exactly one Nerd Font glyph;
  // anything else (an image path included) is not shown as text. The image
  // path was resolved and checked by plugin-metadata.sh; only its shape is
  // checked again here.
  function pluginIconFields(item) {
    var declared = typeof item.icon === "string" ? item.icon : ""
    var file = typeof item.iconFile === "string" ? item.iconFile : ""
    return {
      glyph: declared !== "" && root.leadingIconGlyph(declared) === declared ? declared : "",
      file: /^\/[^\n\r\t]*\.(svg|png)$/i.test(file) ? file : ""
    }
  }

  function iconFileFor(id) {
    var own = root.pluginIcons[id]
    return own && own.file ? own.file : ""
  }

  function iconFor(id) {
    var own = root.pluginIcons[id]
    if (own && own.glyph) return own.glyph
    var map = {
      "io.github.fross100.omaplug": "\udb85\udcd9",
      "adna.bar":            "\uf2f2",
      "adna.bar-switch":     "\uf2f2",
      "adna.clock":          "\uf017",
      "adna.dynamic.island": "\uf5bb",
      "adna.menu":           "\ue900",
      "adna.notifications":  "\uf0f3",
      "adna.weather":        "\uf6c3",
      "hark":                "\uf130",
      "omaconnect":          "\uf1eb",
      "hl.peripheral_battery": "\uf241",
      "io.weirdware.blueferry": "\uf56f",
      "com.aktivesolutions.bw-vault": "\uf3ed",
      "io.github.bmontythe3rd.display-manager": "\uf108",
      "io.github.sirjul1337.lock-explorer": "\uf023",
      "io.github.thisisgm.cliampui": "\uf026",
      "markbusai.opencode-usage": "\uf11b",
      "stappmus.activity-monitor": "\uf080",
      "syntaxboybe.fluxcast": "\uf043",
      "omarchy.agents":      "\uf544",
      "omarchy.background":  "\uf03e",
      "omarchy.bar":         "\uf0c9",
      "omarchy.clipboard":   "\uf328",
      "omarchy.dev-gallery": "\uf121",
      "omarchy.emojis":      "\uf118",
      "omarchy.image-picker": "\uf030",
      "omarchy.lock":        "\uf023",
      "omarchy.notifications": "\uf0f3",
      "omarchy.osd":         "\uf163",
      "omarchy.polkit":      "\uf3ed",
      "omarchy.reminders":   "\uf017"
    }
    if (/clock/i.test(String(id))) return "\uf017"
    var live = root.leadingIconGlyph(root.liveGlyphFor(id))
    if (live) return live
    return map[id] || ""
  }

  readonly property var visibleRows: root.pluginRows.filter(function(p) {
    if (root.removeSelectMode && p.firstParty) return false
    if (root.filterMode === 1 && !p.firstParty) return false
    if (root.filterMode === 2 && p.firstParty) return false
    if (root.filterMode === 4 && String(p.id).indexOf("adna.") !== 0) return false
    if (!root.rowMatchesKind(p)) return false
    var q = root.searchText.trim().toLowerCase()
    if (q === "") return true
    return String(p.name || "").toLowerCase().indexOf(q) !== -1
      || String(p.description || "").toLowerCase().indexOf(q) !== -1
      || String(p.id || "").toLowerCase().indexOf(q) !== -1
      || String(p.author || "").toLowerCase().indexOf(q) !== -1
      || String(p.basedOnAuthor || "").toLowerCase().indexOf(q) !== -1
      || String(p.kinds || "").toLowerCase().indexOf(q) !== -1
  })

  // Plugins with a git remote (what update actually applies to). Local /
  // dev plugins without a remote are skipped from the update list.
  readonly property var updateCheckRows: root.pluginRows.filter(function(p) {
    return p.updatable && root.pluginRepos[String(p.sourceKey)] !== undefined
  })

  // Enabled plugins whose kind can be opened with a shortcut.
  readonly property var shortcutRows: root.pluginRows.filter(function(p) {
    if (!root.pluginEnabled(p.id)) return false
    var kinds = String(p.kinds || "").split(",")
    for (var i = 0; i < kinds.length; i++) {
      var kind = kinds[i].trim()
      if (kind === "bar-widget" || kind === "panel" || kind === "overlay" || kind === "menu")
        return true
    }
    return false
  })

  function updateErrorSuffix(count) {
    return count > 0 ? " (" + count + " error" + (count === 1 ? "" : "s") + ")" : ""
  }

  // Mirrored verbatim in tests/AutoCheckLogic.qml; keep both copies
  // identical, or auto-check-test.sh's sync guard will fail the build.
  // PENDING-UPDATE-COUNT-BEGIN
  readonly property int pendingUpdateCount: {
    var n = 0
    for (var k in root.updateStates) {
      if (root.pluginRepos[k] === undefined) continue
      if (root.updateStates[k] === "UPDATE") n++
    }
    n
  }
  // PENDING-UPDATE-COUNT-END

  readonly property int enabledPluginCount: {
    var n = 0
    for (var i = 0; i < root.pluginRows.length; i++)
      if (root.pluginEnabled(root.pluginRows[i].id)) n++
    n
  }

  readonly property string headerSummary: {
    var parts = []
    parts.push(root.pluginRows.length + " plugins")
    parts.push(root.enabledPluginCount + " enabled")
    if (root.pendingUpdateCount > 0)
      parts.push(root.pendingUpdateCount + " update" + (root.pendingUpdateCount > 1 ? "s" : "") + " available")
    parts.join(" · ")
  }

  readonly property int selectedRemoveCount: {
    var n = 0
    for (var k in root.removeSelection) if (root.removeSelection[k]) n++
    n
  }

  function toggleRemoveSelection(id) {
    var sel = root.removeSelection
    var next = {}
    for (var k in sel) next[k] = sel[k]
    if (next[id] === true) delete next[id]
    else next[id] = true
    root.removeSelection = next
  }

  function removePlugin(id) {
    root.removePending = [id]
    root.removeConfirmOpen = true
  }

  function removeSelected() {
    var ids = []
    for (var k in root.removeSelection) if (root.removeSelection[k]) ids.push(k)
    if (ids.length === 0) return
    root.removePending = ids
    root.removeConfirmOpen = true
  }

  function confirmRemove() {
    root.keepOpenAcrossRebuild()
    root.removeQueue = root.removePending.slice()
    root.removePending = []
    root.removeConfirmOpen = false
    root.removeNext()
  }

  function cancelRemove() {
    root.removePending = []
    root.removeConfirmOpen = false
  }

  function requestRestartShell() {
    root.restartConfirmOpen = true
  }

  function cancelRestartShell() {
    root.restartConfirmOpen = false
  }

  // Clear the QML compile cache and restart the shell. The shell dies as part
  // of the restart, so the whole job is detached with setsid/nohup and the
  // Process that fires it exits immediately.
  function confirmRestartShell() {
    root.restartConfirmOpen = false
    var script = 'rm -rf "$HOME/.cache/quickshell/qmlcache" "$HOME/.cache/quickshell"/qtpipelinecache-*; omarchy-restart-shell'
    restartShellProcess.command = ["bash", "-c",
      'setsid nohup bash -c "$0" >/dev/null 2>&1 &', script]
    restartShellProcess.running = true
  }

  function removeNext() {
    if (root.removeQueue.length === 0) {
      root.removingPlugin = false
      root.removeSelection = {}
      root.removeSummary = "Removed."
      Qt.callLater(function() { root.refreshPlugins() })
      return
    }
    var id = root.removeQueue.shift()
    root.removingPlugin = true
    root.removeSummary = "Removing " + id + "…"
    removeProcess.command = ["bash", "-c", "omarchy plugin remove \"$0\" --yes 2>&1 | { head -c 8192; cat >/dev/null; }; exit ${PIPESTATUS[0]}", id]
    removeProcess.running = true
  }

  function onRemoveFinished(exitCode) {
    var err = String(removeStdout.text || "").trim()
    if (exitCode !== 0) {
      root.removingPlugin = false
      root.removeQueue = []
      root.removeSummary = "Remove failed" + (err ? ": " + err : "")
      return
    }
    Qt.callLater(function() { root.removeNext() })
  }

  function repoUrlFor(sourceKey) {
    return root.pluginRepos[sourceKey] || ""
  }

  function openPluginRepo(sourceKey) {
    var url = Presentation.normalizedGitHubUrl(root.repoUrlFor(sourceKey))
    if (url !== "") root.openExternal(url)
  }

  // Open an http(s) URL in the browser. QDesktopServices can silently no-op
  // under some session setups, so fall back to a detached xdg-open when it
  // reports failure.
  property Process xdgOpenProcess: Process {}
  function openExternal(url) {
    var u = String(url || "")
    if (!/^https?:\/\//.test(u)) return
    console.log("omaplug open:", u)
    if (!Qt.openUrlExternally(u)) {
      console.log("omaplug openUrlExternally failed, falling back to xdg-open")
      xdgOpenProcess.command = ["xdg-open", u]
      xdgOpenProcess.running = true
    }
  }

  function openRowMenu(id, x, y) {
    root.rowMenuId = id
    root.rowMenuPos = { x: x, y: y }
    root.rowMenuOpen = true
  }

  function closeRowMenu() {
    root.rowMenuOpen = false
    root.rowMenuId = ""
  }

  function rowMenuPlugin() {
    for (var i = 0; i < root.pluginRows.length; i++)
      if (root.pluginRows[i].id === root.rowMenuId) return root.pluginRows[i]
    return null
  }

  // Fetches every git-managed plugin's remote and reports which are behind.
  // The script echoes a CHECK line before each plugin so the updates page can
  // show per-plugin progress while the fetch runs, then the result line.
  //
  // helperPath defaults to plugin-state.sh (the manual "Check for updates"
  // button always uses this, unparameterized). The background Timer below
  // instead passes autoCheckCoordinatorPath: the omaplug bar widget exists
  // once per monitor, each running its own independent Panel.qml/Timer, so
  // an unattended tick would otherwise fire N simultaneous, fully redundant
  // fetch passes over every installed plugin. The coordinator wraps
  // plugin-state.sh with a lock + shared cache so only one instance's timer
  // tick actually runs it; the others reuse that output.
  function checkUpdates(helperPath) {
    var dir = (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/omarchy/plugins"
    var helper = helperPath || root.updateHelperPath
    if (!dir || helper === "" || root.checkingUpdates || root.updateDetachedRunning) return
    root.checkingUpdates = true
    root.updateSummary = ""
    // Deliberately not reset: this now also runs unattended in the
    // background (autoUpdateCheckTimer below), and blanking every row/the
    // bar badge back to "Pending" for the duration of a check the user never
    // asked for would read as a regression flashing by on its own. Each
    // plugin's entry is overwritten in place as its fresh CHECK/result line
    // streams in (applyUpdateCheckLine), so a still-installed plugin only
    // ever shows its last known state or a newer one, never a gap.
    root.updateCheckLineBuf = ""
    root.updateCheckProcessed = 0
    root.updateCheckSeen = {}
    root.checkWatchdog.restart()
    updateCheckProcess.command = helper === root.autoCheckCoordinatorPath
      ? ["bash", helper, dir, String(root.autoCheckIntervalHours * 3600)]
      : ["python3", root.runtimeStatePath, "check-manual", dir]
    updateCheckProcess.running = true
  }

  // Runs checkUpdates() on its own, whether or not the panel is open (the
  // BarWidget's Loader keeps this item alive in the background). checkUpdates
  // already no-ops while a check or an update is in flight, so this can't
  // step on a user-initiated check. Toggling autoCheckEnabled pauses/resumes
  // the timer immediately; changing autoCheckIntervalHours re-times it on the
  // next tick without needing a restart.
  Timer {
    id: autoUpdateCheckTimer
    interval: root.autoCheckIntervalHours * 3600000
    running: root.autoCheckEnabled && root.autoCheckCoordinatorPath !== "" && root.hostWidget !== null
    repeat: true
    triggeredOnStart: true
    onTriggered: root.checkUpdates(root.autoCheckCoordinatorPath)
  }

  // Per-line parser for plugin-state.sh output: tab-separated
  // "<state>\t<folderKey>[<\torigin-url>]" records. States beyond CHECK are
  // final; a non-empty origin-url also feeds pluginRepos so row links work.
  function applyUpdateCheckLine(line) {
    var cleanLine = String(line || "").trim()
    if (cleanLine === "") return
    var parts = cleanLine.split("\t")
    if (parts.length < 2) return
    var state = parts[0]
    var key = parts[1]
    if (["CHECK", "CURRENT", "UPDATE", "LOCAL_CHANGES", "LOCAL", "ERROR"].indexOf(state) < 0 || key === "") return
    root.updateCheckSeen[key] = true
    var incoming = Object.assign({}, root.incomingCommits)
    delete incoming[key]
    if ((state === "UPDATE" || state === "CURRENT") && /^[0-9a-f]{40}$/.test(parts[4] || ""))
      incoming[key] = parts[4]
    root.incomingCommits = incoming
    var st = {}
    for (var k in root.updateStates) st[k] = root.updateStates[k]
    st[key] = state
    root.updateStates = st
    // A newer check is fresh evidence about the checkout. Carry the local
    // HEAD from this same inspection so a clean result is never paired with a
    // stale metadata commit, and invalidate evidence on local changes or
    // unreadable status.
    var localHead = /^[0-9a-f]{40}$/.test(parts[5] || "") ? parts[5] : ""
    if (state !== "CHECK") {
      var commitsNow = {}
      for (var cm in (root.pluginCommits || {})) commitsNow[cm] = root.pluginCommits[cm]
      if (localHead !== "") commitsNow[key] = localHead
      else delete commitsNow[key]
      root.pluginCommits = commitsNow
    }
    var detail = String(parts[3] || "").trim()
    if (state === "LOCAL_CHANGES") {
      var dirtyNow = {}
      for (var dk in (root.pluginDirty || {})) dirtyNow[dk] = root.pluginDirty[dk]
      dirtyNow[key] = true
      root.pluginDirty = dirtyNow
    } else if (state === "CURRENT" || state === "UPDATE"
               || (state === "ERROR" && localHead !== "" && detail !== "inspect-failed")) {
      var clean = {}
      for (var ck in (root.pluginDirty || {})) clean[ck] = root.pluginDirty[ck]
      delete clean[key]
      root.pluginDirty = clean
      var okNow = {}
      for (var ok in (root.pluginStatusOk || {})) okNow[ok] = root.pluginStatusOk[ok]
      okNow[key] = true
      root.pluginStatusOk = okNow
    } else if (state === "ERROR" && detail === "inspect-failed") {
      var badNow = {}
      for (var bk in (root.pluginStatusOk || {})) badNow[bk] = root.pluginStatusOk[bk]
      badNow[key] = false
      root.pluginStatusOk = badNow
    } else if (state === "LOCAL" || (state === "ERROR" && localHead === "")) {
      var drop = {}
      for (var dd in (root.pluginDirty || {})) drop[dd] = root.pluginDirty[dd]
      delete drop[key]
      root.pluginDirty = drop
      var unknown = {}
      for (var u in (root.pluginStatusOk || {})) unknown[u] = root.pluginStatusOk[u]
      unknown[key] = false
      root.pluginStatusOk = unknown
    }
    if (state !== "CHECK") {
      var details = {}
      for (var d in root.updateDetails) details[d] = root.updateDetails[d]
      details[key] = String(parts[3] || "").trim().slice(0, 200)
      root.updateDetails = details
    }

    if (parts.length > 2 && parts[2] !== "") {
      var repos = {}
      for (var r in root.pluginRepos) repos[r] = root.pluginRepos[r]
      repos[key] = parts[2]
      root.pluginRepos = repos
    }
  }

  // Incremental per-line parse of the streaming check output. The collector's
  // text is cumulative, so diff from the last-processed offset and buffer the
  // tail until a newline lands. Each plugin is reported as CHECK, then
  // CURRENT/UPDATE/ERROR; updateStates updates live so the updates page's rows
  // flip as the fetch for each plugin completes.
  function applyUpdateCheckData(text) {
    var all = String(text || "")
    if (root.checkingUpdates) root.checkWatchdog.restart()
    var fresh = all.substring(root.updateCheckProcessed)
    root.updateCheckProcessed = all.length
    root.updateCheckLineBuf += fresh
    var idx = root.updateCheckLineBuf.lastIndexOf("\n")
    if (idx < 0) return
    var ready = root.updateCheckLineBuf.substring(0, idx + 1)
    root.updateCheckLineBuf = root.updateCheckLineBuf.substring(idx + 1)
    var lines = ready.split("\n")
    for (var i = 0; i < lines.length; i++) root.applyUpdateCheckLine(lines[i])
  }

  // Finalize after the stream ends: flush any unterminated tail, then compute
  // the summary from the collected per-plugin states.
  function finishUpdateCheck(exitCode) {
    if (root.updateCheckLineBuf !== "") {
      var tail = root.updateCheckLineBuf.trim()
      root.updateCheckLineBuf = ""
      if (tail !== "") root.applyUpdateCheckLine(tail)
    }
    root.checkWatchdog.stop()
    root.checkingUpdates = false
    var states = {}
    for (var oldKey in root.updateStates) states[oldKey] = root.updateStates[oldKey]
    var details = {}
    for (var oldDetail in root.updateDetails) details[oldDetail] = root.updateDetails[oldDetail]
    var commits = {}
    for (var oldCommit in root.pluginCommits) commits[oldCommit] = root.pluginCommits[oldCommit]
    var dirty = {}
    for (var oldDirty in root.pluginDirty) dirty[oldDirty] = root.pluginDirty[oldDirty]
    var statusOk = {}
    for (var oldOk in root.pluginStatusOk) statusOk[oldOk] = root.pluginStatusOk[oldOk]
    var evidenceChanged = false
    for (var i = 0; i < root.updateCheckRows.length; i++) {
      var sourceKey = root.updateCheckRows[i].sourceKey
      if (!root.updateCheckSeen[sourceKey] || !states[sourceKey] || states[sourceKey] === "CHECK") {
        states[sourceKey] = "ERROR"
        if (!details[sourceKey]) details[sourceKey] = "no-result"
        // No result means this checkout was not inspected: drop old evidence
        // so neither view can keep showing Verified from an earlier run.
        if (commits[sourceKey] !== undefined || dirty[sourceKey] !== undefined
            || statusOk[sourceKey] !== false) {
          delete commits[sourceKey]
          delete dirty[sourceKey]
          statusOk[sourceKey] = false
          evidenceChanged = true
        }
      }
    }
    root.updateDetails = details
    root.updateStates = states
    if (evidenceChanged) {
      root.pluginCommits = commits
      root.pluginDirty = dirty
      root.pluginStatusOk = statusOk
    }
    var updates = 0
    var errors = 0
    for (var key in root.updateStates) {
      if (root.updateStates[key] === "UPDATE") updates++
      else if (root.updateStates[key] === "ERROR") errors++
    }
    if (exitCode !== 0)
      root.updateSummary = "Update check failed" + root.updateErrorSuffix(errors)
    else if (updates === 0 && errors === 0)
      root.updateSummary = ""
    else if (updates === 0)
      root.updateSummary = "No updates available" + root.updateErrorSuffix(errors)
    else
      root.updateSummary = updates + " update" + (updates > 1 ? "s" : "") + " available"
        + root.updateErrorSuffix(errors)
  }

  function updatePlugin(sourceKey) {
    root.startDetachedUpdates([sourceKey])
  }

  function updateAll() {
    if (root.checkingUpdates || root.updateDetachedRunning) return
    if (root.bulkUpdateScope !== "all" && root.marketplaceFetching) return
    root.startDetachedUpdates(root.bulkUpdateKeys.slice(), root.bulkUpdateScope !== "all")
  }

  // Launch only the repositories proven updateable by the preceding check.
  // The helper is detached because the first successful merge makes Omarchy
  // unload this panel; progress lives at a stable runtime path so the newly
  // loaded instance can reconnect to the same job.
  function startDetachedUpdates(ids, pin) {
    if (!ids || ids.length === 0 || root.checkingUpdates || root.updateDetachedRunning) return
    if (root.updateRunnerPath === "" || root.updateStatusPath === "") {
      root.updateSummary = "Update helper not found"
      return
    }

    root.updateDetachedRunning = true
    root.updateAwaitingStart = true
    root.updateExpectedJobId = Date.now().toString(36) + "-" + Math.floor(Math.random() * 0x1000000).toString(36)
    root.stopUpdateProbe()
    root.updateProbePid = ""
    root.updatingAll = ids.length > 1
    root.updatingId = ids.length === 1 ? ids[0] : ""
    root.updateSummary = ids.length === 1
      ? "Updating " + ids[0] + "…"
      : "Updating 0 of " + ids.length + "…"

    var launch = [root.updateRunnerPath, root.updateStatusPath, root.updateExpectedJobId]
    for (var i = 0; i < ids.length; i++) {
      // A verified/pending batch is pinned to the exact commit the check saw;
      // the helper installs that SHA, never a re-fetched upstream HEAD.
      var commit = pin ? String(root.incomingCommits[ids[i]] || "") : ""
      launch.push(/^[0-9a-f]{40}$/.test(commit) ? ids[i] + "@" + commit : ids[i])
    }
    try {
      Quickshell.execDetached(launch)
    } catch (e) {
      root.markUpdateInterrupted("Update could not start")
      return
    }
    updateStartTimer.restart()
    updateStatusPoll.restart()
    updateStatusFile.reload()
  }

  function applyUpdateJobStatus(text) {
    var raw = text === undefined ? updateStatusFile.text() : text
    if (String(raw || "").trim() === "") return

    var lines = String(raw).split("\n")
    var jobId = ""
    var pid = ""
    var total = 0
    var current = ""
    var completed = 0
    var failures = 0
    var finished = 0
    var done = false
    var outcomes = {}

    for (var i = 0; i < lines.length; i++) {
      var parts = lines[i].split("\t")
      var event = parts[0]
      if (event === "job") jobId = parts[1] || ""
      else if (event === "pid") pid = parts[1] || ""
      else if (event === "total") total = parseInt(parts[1] || "0")
      else if (event === "start") current = parts[1] || ""
      else if (event === "ok") {
        outcomes[parts[1]] = "CURRENT"
        completed++
        if (current === parts[1]) current = ""
      } else if (event === "failed") {
        outcomes[parts[1]] = "ERROR"
        completed++
        failures++
        if (current === parts[1]) current = ""
      } else if (event === "finished") {
        finished = parseInt(parts[1] || "0")
      } else if (event === "done") {
        done = true
        completed = parseInt(parts[1] || String(completed)) + parseInt(parts[2] || String(failures))
        failures = parseInt(parts[2] || String(failures))
      }
    }

    // A previous completed job may still be present while the newly detached
    // helper starts. Ignore it until this panel sees its own job id. A panel
    // recreated by Omarchy's hot reload has no expectation and adopts the
    // current job from disk instead.
    var expectingJob = root.updateExpectedJobId !== ""
    if (jobId === "" || (expectingJob && jobId !== root.updateExpectedJobId)) return
    if (!expectingJob && done && finished > 0
        && Date.now() / 1000 - finished > root.completedUpdateJobMaxAgeSeconds) return
    root.updateExpectedJobId = jobId
    root.updateAwaitingStart = false
    updateStartTimer.stop()
    if (pid !== root.updateProbePid) {
      root.stopUpdateProbe()
      root.updateProbePid = pid
    }

    var states = {}
    for (var key in root.updateStates) states[key] = root.updateStates[key]
    for (var outcome in outcomes) states[outcome] = outcomes[outcome]
    root.updateStates = states
    root.updatingAll = total > 1
    root.updatingId = current

    if (done) {
      root.updateDetachedRunning = false
      root.updateAwaitingStart = false
      root.updatingAll = false
      root.updatingId = ""
      root.stopUpdateProbe()
      root.updateProbePid = ""
      updateStartTimer.stop()
      updateStatusPoll.stop()
      var successes = Math.max(0, completed - failures)
      if (failures === 0)
        root.updateSummary = successes === 1 ? "1 plugin updated" : successes + " plugins updated"
      else
        root.updateSummary = successes + " updated, " + failures + " failed"
      root.refreshPlugins()
      return
    }

    root.updateDetachedRunning = true
    root.updateSummary = total > 1
      ? "Updating " + completed + " of " + total + (current ? ": " + current : "") + "…"
      : (current ? "Updating " + current + "…" : "Preparing update…")
    updateStatusPoll.restart()
  }

  function recoverExistingUpdateOrFailStart() {
    if (!root.updateAwaitingStart) return
    root.updateAwaitingStart = false
    root.updateExpectedJobId = ""
    root.updateDetachedRunning = false
    root.stopUpdateProbe()
    root.applyUpdateJobStatus()
    if (!root.updateDetachedRunning)
      root.markUpdateInterrupted("Update could not start. Another update may already be running.")
  }

  function markUpdateInterrupted(message) {
    root.updateDetachedRunning = false
    root.updateAwaitingStart = false
    root.updatingAll = false
    root.updatingId = ""
    root.updateExpectedJobId = ""
    root.stopUpdateProbe()
    root.updateProbePid = ""
    updateStartTimer.stop()
    updateStatusPoll.stop()
    root.updateSummary = message || "Update interrupted. Check again."
  }

  // Fetches the public marketplace catalog (size-capped by the helper) and
  // builds the id -> {verified} map.
  function fetchMarketplace() {
    if (root.marketplaceFetching || root.marketplaceHelperPath === "") return
    root.marketplaceFetching = true
    root.marketplaceFetchFailed = false
    // Once this panel has a parsed copy, the helper can answer an unchanged
    // catalog with empty output (304), skipping the multi-megabyte re-parse.
    if (root.marketplaceLoaded)
      marketplaceProcess.command = [root.marketplaceHelperPath, "--skip-unchanged"]
    else
      marketplaceProcess.command = [root.marketplaceHelperPath]
    marketplaceProcess.running = true
  }

  function applyMarketplaceCatalog(text) {
    root.marketplaceFetching = false
    root.marketplaceFetchedAt = String(new Date().toISOString())
    var map = {}
    try {
      var catalog = JSON.parse(String(text || "{}"))
      if (!catalog || typeof catalog !== "object" || !Array.isArray(catalog.plugins))
        throw new Error("catalog.plugins is not an array")
      var plugins = catalog.plugins
      for (var i = 0; i < plugins.length; i++) {
        var entry = plugins[i]
        if (!entry || typeof entry.id !== "string" || !entry.id) continue
        map[entry.id] = {
          name: typeof entry.name === "string" ? entry.name : "",
          version: entry.version !== undefined ? String(entry.version) : "",
          author: typeof entry.author === "string" ? entry.author : "",
          description: typeof entry.description === "string" ? entry.description : "",
          icon: typeof entry.icon === "string" ? entry.icon : "",
          repositoryUrl: typeof entry.repositoryUrl === "string" ? entry.repositoryUrl
            : typeof entry.sourceUrl === "string" ? entry.sourceUrl
            : typeof entry.source === "string" ? entry.source
            : typeof entry.installCommand === "string" ? ((entry.installCommand.match(/https:\/\/github\.com\/[^\s`]+/) || [""])[0]) : "",
          verified: entry.verificationStatus === "verified",
          snapshotCommit: typeof entry.verificationCommit === "string" ? entry.verificationCommit : "",
          snapshotStatus: String(entry.verificationCoverage || entry.verificationSnapshotStatus || entry.verificationStatus || ""),
          upstreamCommit: typeof entry.upstreamObservedCommit === "string" ? entry.upstreamObservedCommit : "",
          releaseUrl: entry.repositoryRelease && typeof entry.repositoryRelease.url === "string" ? entry.repositoryRelease.url : ""
        }
      }
    } catch (e) {
      root.marketplaceLoaded = false
      root.marketplaceFetchFailed = true
      console.warn("marketplace catalog parse failed:", e)
      return
    }
    root.marketplaceLoaded = true
    root.marketplaceMap = map
    root.mergeMarketplaceMetadata(map)
    console.log("marketplace entries:", Object.keys(map).length)
  }

  function mergeMarketplaceMetadata(map) {
    var rows = []
    for (var i = 0; i < root.pluginRows.length; i++) {
      var row = root.pluginRows[i]
      var item = map[String(row.id)] || {}
      rows.push({
        id: row.id,
        name: row.name || item.name || row.id,
        version: row.version !== "unknown" ? row.version : (item.version || "unknown"),
        author: row.author || item.author || "",
        description: row.description || item.description || "",
        basedOnAuthor: row.basedOnAuthor || "",
        basedOnUrl: row.basedOnUrl || "",
        kinds: row.kinds,
        canDisable: row.canDisable,
        firstParty: row.firstParty,
        sourceDir: row.sourceDir,
        sourceKey: row.sourceKey,
        updatable: row.updatable,
        enabled: row.enabled
      })
    }
    root.pluginRows = rows
  }

  property Process marketplaceProcess: Process {
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.marketplaceFetching = false
        root.marketplaceFetchFailed = true
        if (exitCode === 63)
          console.warn("marketplace catalog fetch failed: catalog exceeded the 64 MiB fetch cap (exit 63)")
        else
          console.warn("marketplace catalog fetch failed, exit code:", exitCode)
        return
      }
      var catalogText = String(marketplaceStdout.text || "")
      if (root.marketplaceLoaded && catalogText.trim() === "") {
        root.marketplaceFetching = false
        root.marketplaceFetchedAt = String(new Date().toISOString())
        return
      }
      root.applyMarketplaceCatalog(catalogText)
    }
    stdout: StdioCollector {
      id: marketplaceStdout
      waitForEnd: true
    }
  }

  property Process updateCheckProcess: Process {
    onExited: function(exitCode) {
      console.log("updateCheckProcess onExited exitCode=", exitCode)
      root.finishUpdateCheck(exitCode)
    }
    stdout: StdioCollector {
      id: updateCheckStdout
      waitForEnd: false
      onTextChanged: root.applyUpdateCheckData(updateCheckStdout.text)
    }
  }

  // Liveness probe for the detached update runner: one persistent shell waits
  // for the recorded pid instead of spawning a process on every poll. A short
  // grace timer lets a done marker land before treating the exit as death.
  function stopUpdateProbe() {
    updateProbeConfirm.stop()
    root.updateProbedPid = ""
    if (updateProbeProcess.running) updateProbeProcess.running = false
  }

  function ensureUpdateProbe() {
    if (!root.updateDetachedRunning || root.updateAwaitingStart) return
    var pid = root.updateProbePid
    if (!/^[0-9]+$/.test(pid)) return
    if (updateProbeProcess.running && root.updateProbedPid === pid) return
    root.stopUpdateProbe()
    updateProbeProcess.command = ["bash", "-c",
      'while kill -0 "$0" 2>/dev/null; do sleep 2; done', pid]
    root.updateProbedPid = pid
    updateProbeProcess.running = true
  }

  property Process updateProbeProcess: Process {
    onExited: function(exitCode) {
      if (root.updateProbedPid === "" || root.updateProbedPid !== root.updateProbePid) return
      if (!root.updateDetachedRunning || root.updateAwaitingStart) return
      root.updateProbedPid = ""
      root.updateProbePid = ""
      updateStatusFile.reload()
      updateProbeConfirm.restart()
    }
  }

  Timer {
    id: updateProbeConfirm
    interval: 1200
    repeat: false
    onTriggered: {
      if (!root.updateDetachedRunning || root.updateAwaitingStart) return
      root.markUpdateInterrupted("Update stopped unexpectedly. Check again.")
    }
  }

  FileView {
    id: updateStatusFile
    path: root.updateStatusPath
    watchChanges: true
    printErrors: false
    preload: false
    onFileChanged: reload()
    onLoaded: root.applyUpdateJobStatus(text())
  }

  Timer {
    id: updateStartTimer
    interval: 3000
    repeat: false
    onTriggered: root.recoverExistingUpdateOrFailStart()
  }

  // Fallback poll: FileView watches the status file natively; the timer only
  // re-reads natively (no subprocess) and ensures the liveness probe exists.
  Timer {
    id: updateStatusPoll
    interval: 2000
    repeat: true
    running: root.updateDetachedRunning
    onTriggered: {
      updateStatusFile.reload()
      root.ensureUpdateProbe()
    }
  }

  // Launches the detached install helper. It only needs to start the
  // setsid/nohup command and exit, so no output collection is required.
  property Process installLaunchProcess: Process {
    onExited: function(exitCode) {
    }
  }

  property Process removeProcess: Process {
    onExited: function(exitCode) {
      root.onRemoveFinished(exitCode)
    }
    stdout: StdioCollector { id: removeStdout; waitForEnd: true }
  }

  // Launches the detached shell restart. The shell dies mid-command, so the
  // work runs setsid/nohup from a short-lived Process that exits immediately.
  property Process restartShellProcess: Process {
    onExited: function(exitCode) {
    }
  }

  // Only accepts GitHub repository URLs (https or git@). Mirrors the
  // marketplace's github-repository validation and how omarchy plugin/theme
  // installs are expected to use github links (omarchy plugin add
  // https://github.com/owner/repo.git). Rejects non-GitHub hosts and any
  // whitespace (space, tab, newline) to avoid crafted markup.
  function isValidGitHubRepoUrl(url) {
    if (!url || typeof url !== "string") return false
    if (/\s/.test(url)) return false
    var u = url.replace(/[.,;!?]+$/, "")
    var httpsPat = /^https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(?:\.git)?\/?$/
    if (httpsPat.test(u)) {
      var m = u.match(/^https:\/\/github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)(?:\.git)?\/?$/)
      if (m) {
        var owner = m[1], repo = m[2].replace(/\.git$/, "")
        if (owner.indexOf("..") !== -1 || repo.indexOf("..") !== -1) return false
        if (!/^[A-Za-z0-9]/.test(owner) || !/^[A-Za-z0-9]/.test(repo)) return false
      }
      return true
    }
    var sshPat = /^git@github\.com:[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(?:\.git)?\/?$/
    if (sshPat.test(u)) {
      var n = u.match(/^git@github\.com:([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)(?:\.git)?\/?$/)
      if (n) {
        var o = n[1], r = n[2].replace(/\.git$/, "")
        if (o.indexOf("..") !== -1 || r.indexOf("..") !== -1) return false
        if (!/^[A-Za-z0-9]/.test(o) || !/^[A-Za-z0-9]/.test(r)) return false
      }
      return true
    }
    var sshUrlPat = /^ssh:\/\/git@github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)(?:\.git)?\/?$/
    if (sshUrlPat.test(u)) {
      var g = u.match(/^ssh:\/\/git@github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)(?:\.git)?\/?$/)
      if (g) {
        var go = g[1], gr = g[2].replace(/\.git$/, "")
        if (go.indexOf("..") !== -1 || gr.indexOf("..") !== -1) return false
        if (!/^[A-Za-z0-9]/.test(go) || !/^[A-Za-z0-9]/.test(gr)) return false
      }
      return true
    }
    return false
  }

  // Accepts either a bare GitHub URL or a full `omarchy plugin add <url>`
  // command. Returns the validated GitHub URL, or "" if none found or not GitHub.
  function extractInstallUrl(text) {
    var t = String(text || "").trim()
    if (t === "") return ""
    function isValid(tok) {
      tok = tok.replace(/[.,;!?]+$/, "")
      return isValidGitHubRepoUrl(tok)
    }
    if (!/\s/.test(t)) {
      return isValid(t) ? t.replace(/[.,;!?]+$/, "") : ""
    }
    var tokens = t.split(/\s+/)
    for (var i = 0; i < tokens.length; i++) {
      var tok = tokens[i].replace(/[.,;!?]+$/, "")
      if (isValid(tok)) return tok
    }
    return ""
  }

  // Called from the install dialog: extract the URL and ask for
  // confirmation. Only GitHub URLs are accepted (https://github.com/owner/repo
  // or git@github.com:owner/repo.git), matching omarchy plugin/theme
  // expectations and preventing arbitrary host installs. The plugin is
  // installed but NOT enabled by default.
  function requestInstall(rawText) {
    if (reviewProcess.running) return
    var raw = String(rawText || "").trim()
    if (raw === "") return
    var url = root.extractInstallUrl(raw)
    if (url === "") {
      root.installResult = "Please enter a valid GitHub repository URL (https://github.com/owner/repo or git@github.com:owner/repo.git)"
      root.installFailed = true
      return
    }
    root.installFailed = false
    root.installResult = ""
    root.installPendingUrl = url
    root.reviewRepository = ({})
    root.fetchMarketplace()
    if (!reviewProcess.running) {
      reviewProcess.command = ["python3", root.runtimeStatePath, "review", url]
      reviewProcess.running = true
    }
    root.installConfirmOpen = true
  }

  property Process reviewProcess: Process {
    stdout: StdioCollector { id: reviewOutput; waitForEnd: true }
    onExited: function(exitCode) {
      if (command[3] !== root.installPendingUrl) return
      try {
        root.reviewRepository = exitCode === 0 ? JSON.parse(reviewOutput.text) : ({})
      } catch (e) { root.reviewRepository = ({}) }
    }
  }

  function reviewVerificationStatus() {
    var entry = root.installReviewEntry()
    if (root.marketplaceFetching || reviewProcess.running) return "Checking…"
    if (root.marketplaceFetchFailed) return "Unable to check"
    if (!entry) return "Not listed on Marketplace"
    if (!entry.verified && entry.snapshotStatus !== "update-unverified") return "Unverified"
    var commit = String(root.reviewRepository.commit || "")
    if (!commit || !entry.snapshotCommit) return "Unable to check"
    if (commit !== entry.snapshotCommit) return "Update Unverified"
    // The install action clones the repository HEAD, not the verified snapshot,
    // so never claim the verified commit on the install confirmation.
    return entry.verified ? "Listed · installs HEAD" : "Update Unverified"
  }

  function installReviewEntry() {
    var url = Presentation.normalizedGitHubUrl(root.installPendingUrl)
    if (url === "") return null
    var repo = url.substring(url.lastIndexOf("/") + 1).toLowerCase()
    var parts = url.split("/")
    var owner = parts.length > 1 ? parts[parts.length - 2].toLowerCase().replace(/[^a-z0-9]/g, "") : ""
    var repoSlug = repo.replace(/^omarchy[-_]/, "").replace(/[^a-z0-9]/g, "")
    for (var id in root.marketplaceMap) {
      var entry = root.marketplaceMap[id]
      var listedRepo = Presentation.normalizedGitHubUrl(entry.repositoryUrl).toLowerCase()
      var listedId = String(id).toLowerCase()
      var idSlug = listedId.replace(/[^a-z0-9]/g, "")
      if (listedRepo === url.toLowerCase() || listedId === repo
          || (repoSlug !== "" && idSlug.indexOf(repoSlug) !== -1 && (owner === "" || idSlug.indexOf(owner) !== -1)))
        return entry
    }
    return null
  }

  function installReviewEntryId() {
    var entry = root.installReviewEntry()
    if (!entry) return ""
    for (var id in root.marketplaceMap)
      if (root.marketplaceMap[id] === entry) return String(id)
    return ""
  }

  function installAlreadyInstalled() {
    var target = Presentation.normalizedGitHubUrl(root.installPendingUrl).toLowerCase()
    if (target === "") return false
    for (var key in root.pluginRepos) {
      var repo = Presentation.normalizedGitHubUrl(root.pluginRepos[key]).toLowerCase()
      if (repo !== "" && repo === target) return true
    }
    return false
  }

  function installPlugin() {
    var url = root.installPendingUrl
    if (url === "") return
    root.installConfirmOpen = false
    root.installRunning = true
    root.installFailed = false
    root.installResult = "Installing " + url + "…"
    root.startDetachedInstall(url)
  }

  // Structured status is separate from installer output and survives reloads.
  property string installExpectedJobId: ""

  function startDetachedInstall(url) {
    root.installExpectedJobId = Date.now().toString(36) + "-" + Math.floor(Math.random() * 0x1000000).toString(36)
    root.installDetachedRunning = true
    root.installResult = "Installing " + url + "…"
    root.installWatchdog.restart()
    try {
      Quickshell.execDetached(["python3", root.runtimeStatePath, "install", url, root.installExpectedJobId])
    } catch (e) {
      root.installDetachedRunning = false
      root.installRunning = false
      root.installFailed = true
      root.installResult = "Install could not start"
      root.installWatchdog.stop()
    }
    installStatusFile.reload()
  }

  function cancelInstallConfirm() {
    root.installPendingUrl = ""
    root.installConfirmOpen = false
  }

  FileView {
    id: installStatusFile
    path: root.installStatusPath
    watchChanges: true
    printErrors: false
    preload: false
    onFileChanged: reload()
    onLoaded: if (root.installDetachedRunning) root.onInstallStatusUpdate(text())
  }

  // Fallback native reload while an install is active (no child process).
  Timer {
    interval: 2000
    repeat: true
    running: root.installDetachedRunning
    onTriggered: installStatusFile.reload()
  }

  function onInstallStatusUpdate(text) {
    var raw = text === undefined ? installStatusFile.text() : text
    var data
    try { data = JSON.parse(String(raw)) } catch (e) { return }
    if (!data || typeof data.job !== "string"
        || (root.installExpectedJobId !== "" && data.job !== root.installExpectedJobId)) return
    if (root.installExpectedJobId === "" && data.running !== true
        && (!data.finished || Date.now() / 1000 - data.finished > 300)) return
    root.installExpectedJobId = data.job
    root.installDetachedRunning = data.running === true
    root.installRunning = root.installDetachedRunning
    if (root.installRunning) {
      root.installResult = "Installing…"
      if (!root.installWatchdog.running) root.installWatchdog.restart()
      return
    }
    root.installWatchdog.stop()
    root.installFailed = data.failed !== false
    root.installResult = root.installFailed
      ? "Install failed"
      : "Installed. Review the code, then enable it in the list."
    root.refreshPlugins()
  }

  function runQueuedRefresh() {
    if (!root.refreshQueued) return
    if (root.pluginListProcess.running || root.pluginConfigProcess.running
        || root.pluginManifestProcess.running) return
    root.refreshQueued = false
    root.refreshPlugins()
  }

  function refreshPlugins() {
    if (root.pluginListProcess.running || root.pluginConfigProcess.running
        || root.pluginManifestProcess.running) {
      root.refreshQueued = true
      return
    }
    root.refreshQueued = false
    root.pluginListProcess.command = ["omarchy", "plugin", "list", "--json"]
    root.pluginListProcess.running = true
    root.pluginConfigProcess.command = ["omarchy-shell", "shell", "listShellConfig"]
    root.pluginConfigProcess.running = true
  }

  function parseCommandJson(text) {
    var output = String(text || "")
    var lines = output.split(/\r?\n/)
    for (var i = 0; i < lines.length; i++) {
      if (/^[\[{]/.test(lines[i].trim()))
        return JSON.parse(lines.slice(i).join("\n"))
    }
    return JSON.parse(output)
  }

  function applyPluginConfig(text) {
    var config = {}
    try { config = root.parseCommandJson(text || "{}") }
    catch (e) { console.warn("Could not parse omarchy shell config:", e); return }
    var nested = Object.create(null)
    var layout = config.bar && config.bar.layout ? config.bar.layout : {}
    for (var section in layout) {
      var entries = Array.isArray(layout[section]) ? layout[section] : []
      for (var i = 0; i < entries.length; i++) {
        var widgets = entries[i] && Array.isArray(entries[i].widgets) ? entries[i].widgets : []
        for (var j = 0; j < widgets.length; j++) nested[String(widgets[j])] = true
        // Drawer hosts (e.g. Nook) keep children as `items` entries, not `widgets` ids.
        var items = entries[i] && Array.isArray(entries[i].items) ? entries[i].items : []
        for (var k = 0; k < items.length; k++) {
          var itemId = items[k] && typeof items[k] === "object" ? items[k].id : items[k]
          if (itemId) nested[String(itemId)] = true
        }
      }
    }
    var folderWidgets = config.bar && config.bar.pluginFolder
      && Array.isArray(config.bar.pluginFolder.widgets) ? config.bar.pluginFolder.widgets : []
    for (var k = 0; k < folderWidgets.length; k++) {
      var folderId = folderWidgets[k] && typeof folderWidgets[k] === "object"
        ? folderWidgets[k].id : folderWidgets[k]
      if (folderId) nested[String(folderId)] = true
    }
    root.nestedWidgetIds = nested
  }

  function applyPluginList(text) {
    var catalog
    try { catalog = root.parseCommandJson(text) }
    catch (e) {
      console.warn("Could not parse omarchy plugin list:", e)
      pluginRows = []
      return
    }
    if (!Array.isArray(catalog)) {
      pluginRows = []
      return
    }
    var rows = []
    for (var i = 0; i < catalog.length; i++) {
      var m = catalog[i]
      if (!m || typeof m !== "object" || !m.id) continue
      var id = String(m.id)
      var kinds = Array.isArray(m.kinds) ? m.kinds : []
      var isBarOption = kinds.indexOf("bar") !== -1
      rows.push({
        id: id,
        name: m.name || id,
        version: "unknown",
        author: "",
        description: "",
        basedOnAuthor: "",
        basedOnUrl: "",
        kinds: kinds.join(", "),
        canDisable: !isBarOption,
        firstParty: m.firstParty === true,
        sourceDir: "",
        sourceKey: id,
        updatable: m.firstParty !== true,
        enabled: m.enabled === true
      })
    }
    rows.sort(function(a, b) {
      var ka = a.firstParty ? 0 : 1
      var kb = b.firstParty ? 0 : 1
      if (ka !== kb) return ka - kb
      return String(a.name).localeCompare(String(b.name))
    })
    pluginRows = rows
    root.mergeMarketplaceMetadata(root.marketplaceMap)
    root.pluginManifestProcess.command = ["bash",
      decodeURIComponent(String(Qt.resolvedUrl("plugin-metadata.sh")).replace(/^file:\/\//, "")),
      Quickshell.env("OMARCHY_PATH")]
    root.pluginManifestProcess.running = true
  }

  // Optional fork attribution: { "author": "...", "url": "https://github.com/..." }.
  function basedOnFields(value) {
    if (!value || typeof value !== "object" || Array.isArray(value))
      return { basedOnAuthor: "", basedOnUrl: "" }
    return {
      basedOnAuthor: typeof value.author === "string" ? value.author.trim().slice(0, 128) : "",
      basedOnUrl: typeof value.url === "string" ? value.url.trim().slice(0, 512) : ""
    }
  }

  function applyPluginMetadata(text) {
    var metadata = {}
    var icons = {}
    var repos = {}
    var commits = {}
    var dirty = {}
    var statusOk = {}
    var lines = String(text || "").trim().split("\n")
    for (var i = 0; i < lines.length; i++) {
      try {
        var item = JSON.parse(lines[i])
        if (item && item.id) {
          metadata[String(item.id)] = item
          icons[String(item.id)] = root.pluginIconFields(item)
          if (!item.firstParty) {
            var repoKey = typeof item.repoKey === "string" && item.repoKey
              ? item.repoKey : String(item.id)
            if (typeof item.repoUrl === "string" && item.repoUrl !== "")
              repos[repoKey] = item.repoUrl
            if (typeof item.commit === "string" && /^[0-9a-f]{40}$/.test(item.commit))
              commits[repoKey] = item.commit
            if (item.dirty === true) dirty[repoKey] = true
            if (item.statusOk === true) statusOk[repoKey] = true
          }
        }
      } catch (e) { }
    }
    root.pluginIcons = icons
    root.pluginRepos = repos
    root.pluginCommits = commits
    root.pluginDirty = dirty
    root.pluginStatusOk = statusOk
    var rows = []
    if (root.pluginRows.length === 0) {
      for (var id in metadata) {
        var fallback = metadata[id]
        var fallbackKinds = Array.isArray(fallback.kinds) ? fallback.kinds : []
        var fallbackBasedOn = root.basedOnFields(fallback.basedOn)
        rows.push({
          id: id,
          name: fallback.name || id,
          version: fallback.version || "unknown",
          author: fallback.author || "",
          description: fallback.description || "",
          basedOnAuthor: fallbackBasedOn.basedOnAuthor,
          basedOnUrl: fallbackBasedOn.basedOnUrl,
          kinds: fallbackKinds.join(", "),
          canDisable: fallbackKinds.indexOf("bar") === -1,
          firstParty: fallback.firstParty === true,
          sourceDir: "",
          sourceKey: fallback.firstParty === true || typeof fallback.repoKey !== "string"
            || fallback.repoKey === "" ? id : fallback.repoKey,
          updatable: fallback.firstParty !== true,
          enabled: false
        })
      }
    }
    for (var j = 0; j < root.pluginRows.length; j++) {
      var row = root.pluginRows[j]
      var item = metadata[row.id]
      if (!item) {
        rows.push(row)
        continue
      }
      var basedOn = root.basedOnFields(item.basedOn)
      rows.push({
        id: row.id,
        name: item.name || row.name,
        version: item.version || row.version,
        author: item.author || row.author,
        description: item.description || row.description,
        basedOnAuthor: basedOn.basedOnAuthor || row.basedOnAuthor || "",
        basedOnUrl: basedOn.basedOnUrl || row.basedOnUrl || "",
        kinds: Array.isArray(item.kinds) ? item.kinds.join(", ") : row.kinds,
        canDisable: row.canDisable,
        firstParty: row.firstParty,
        sourceDir: row.sourceDir,
        sourceKey: row.firstParty === true || typeof item.repoKey !== "string"
          || item.repoKey === "" ? row.sourceKey : item.repoKey,
        updatable: row.updatable,
        enabled: row.enabled
      })
    }
    root.pluginRows = rows
    return metadata
  }

  function setPluginEnabled(id, value) {
    if (root.pluginToggleProcess.running) return
    // Bar options cannot be disabled directly (they are bar placements);
    // guard here so a stale UI can't fight the registry.
    for (var i = 0; i < root.pluginRows.length; i++) {
      var row = root.pluginRows[i]
      if (row.id === id && value === false && row.canDisable === false) return
    }
    root.keepOpenAcrossRebuild()
    var nested = root.nestedWidgetIds[String(id)] === true
    var helper = String(Qt.resolvedUrl("nested-widget-toggle.sh")).replace(/^file:\/\//, "")
    root.pluginToggleProcess.command = !value && nested
      ? ["setsid", "-f", helper, id, "disable"]
      : ["omarchy", "plugin", value ? "enable" : "disable", id]
    root.pluginToggleProcess.running = true
  }

  function pluginEnabled(id) {
    for (var i = 0; i < root.pluginRows.length; i++)
      if (root.pluginRows[i].id === id)
        return root.pluginRows[i].enabled === true || root.nestedWidgetIds[String(id)] === true
    return false
  }

  // Bar-widget placement via the same CLI the bar group uses. Upstream
  // drives enable/disable through `omarchy plugin …` subprocesses, so move
  // follows the same pattern with `omarchy bar move` instead of touching
  // the shell registry (which user panels no longer reach).
  readonly property var barSections: ["left", "centerBegin", "center", "centerEnd", "right"]
  readonly property var widgetSections: root.barSections.concat(["folder"])
  property var barLayoutCache: ({})
  property Process barLayoutProcess: Process {
    onExited: function(exitCode) {
      if (exitCode === 0) root.applyBarLayout(barLayoutStdout.text)
    }
    stdout: StdioCollector {
      id: barLayoutStdout
      waitForEnd: true
    }
  }
  property Process barMoveProcess: Process {
    onExited: function(exitCode) {
      var err = String(barMoveStdout.text || "").trim()
      if (exitCode !== 0) {
        root.moveSummary = "Move failed" + (err ? ": " + err : "")
      } else if (root.movePending !== "") {
        root.moveSummary = "Moved " + root.movePending + "."
      }
      root.movePending = ""
      root.refreshBarLayout()
      root.refreshPlugins()
    }
    stdout: StdioCollector {
      id: barMoveStdout
      waitForEnd: true
    }
  }
  property string movePending: ""
  property string folderLayoutHelperPath: ""

  property Process folderMoveProcess: Process {
    onExited: function(exitCode) {
      var err = String(folderMoveStdout.text || "").trim()
      if (exitCode !== 0) root.moveSummary = "Move failed" + (err ? ": " + err : "")
      else if (root.movePending !== "") root.moveSummary = "Moved " + root.movePending + "."
      root.movePending = ""
      root.refreshBarLayout()
      root.refreshPlugins()
    }
    stdout: StdioCollector { id: folderMoveStdout; waitForEnd: true }
  }

  function refreshBarLayout() {
    if (root.barLayoutProcess.running) return
    var configHome = Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"
    root.barLayoutProcess.command = ["cat", configHome + "/omarchy/shell.json"]
    root.barLayoutProcess.running = true
  }

  function applyBarLayout(text) {
    var config
    try { config = JSON.parse(String(text || "")) }
    catch (e) {
      console.warn("Could not parse shell.json for bar layout:", e)
      return
    }
    var layout = config && config.bar ? config.bar.layout : null
    var next = { folder: [] }
    var sections = root.barSections
    for (var s = 0; s < sections.length; s++) {
      var entries = layout && Array.isArray(layout[sections[s]]) ? layout[sections[s]] : []
      var ids = []
      for (var i = 0; i < entries.length; i++) {
        var entry = entries[i]
        var id = entry && typeof entry === "object" ? entry.id : entry
        if (id) ids.push(String(id))
      }
      next[sections[s]] = ids
    }
    var folder = config && config.bar && config.bar.pluginFolder
      && Array.isArray(config.bar.pluginFolder.widgets) ? config.bar.pluginFolder.widgets : []
    for (var f = 0; f < folder.length; f++) {
      var entry = folder[f]
      var id = entry && typeof entry === "object" ? entry.id : entry
      if (id) next.folder.push(String(id))
    }
    root.barLayoutCache = next
  }

  // Move state for the row-menu "Move to" actions. Only bar-widgets that are
  // currently on the bar can move; anything else hides the menu entries.
  function barSectionFor(id) {
    var sections = root.widgetSections
    for (var s = 0; s < sections.length; s++) {
      var ids = root.barLayoutCache[sections[s]] || []
      if (ids.indexOf(String(id)) !== -1) return sections[s]
    }
    return ""
  }

  function rowKinds(id) {
    for (var i = 0; i < root.pluginRows.length; i++)
      if (root.pluginRows[i].id === String(id)) return String(root.pluginRows[i].kinds || "")
    return ""
  }

  function rowName(id) {
    for (var i = 0; i < root.pluginRows.length; i++)
      if (root.pluginRows[i].id === String(id)) return String(root.pluginRows[i].name || id)
    return String(id)
  }

  function canMoveWidget(id) {
    if (rowKinds(id).split(", ").indexOf("bar-widget") === -1) return false
    return root.barSectionFor(id) !== ""
  }

  function moveWidgetToSection(id, section) {
    if (root.widgetSections.indexOf(section) === -1) return
    if (section === "folder" || root.barSectionFor(id) === "folder") {
      var targetIndex = section === "folder" ? (root.barLayoutCache.folder || []).length : 0
      root.moveWidgetToPosition(id, section, targetIndex)
      return
    }
    if (root.barMoveProcess.running || root.folderMoveProcess.running) return
    if (root.barSectionFor(id) === section) return
    root.keepOpenAcrossRebuild()
    root.movePending = id + " to " + section
    root.moveSummary = "Moving " + id + "…"
    root.barMoveProcess.command = ["omarchy", "bar", "move", id, "--section", section]
    root.barMoveProcess.running = true
  }

  function moveWidgetToPosition(id, section, index) {
    if (root.widgetSections.indexOf(section) === -1) return
    if (root.barMoveProcess.running || root.folderMoveProcess.running) return
    root.keepOpenAcrossRebuild()
    var target = Math.max(0, Math.floor(Number(index) || 0))
    root.movePending = id + " to " + section
    root.moveSummary = "Moving " + id + "…"
    if (section === "folder" || root.barSectionFor(id) === "folder") {
      var command = ["python3", root.folderLayoutHelperPath, id, section, String(target)]
      var kinds = root.rowKinds(id).split(", ")
      if (section === "folder" && kinds.some(function(kind) {
        return ["panel", "service", "overlay", "menu"].indexOf(kind) !== -1
      })) command.push("--keep-loaded")
      root.folderMoveProcess.command = command
      root.folderMoveProcess.running = true
      return
    }
    root.barMoveProcess.command = ["omarchy", "bar", "move", id, "--section", section, "--index", String(target)]
    root.barMoveProcess.running = true
  }

  // Live bar layout grouped per section for the layout board.
  function layoutSections() {
    var out = []
    var sections = root.widgetSections
    for (var s = 0; s < sections.length; s++) {
      var ids = root.barLayoutCache[sections[s]] || []
      var items = []
      for (var i = 0; i < ids.length; i++) {
        items.push({ id: ids[i], name: root.rowName(ids[i]) })
      }
      out.push({ section: sections[s], entries: items })
    }
    return out
  }

  Component.onCompleted: {
    console.log("Panel.qml loaded, filterMode=", root.filterMode, "rows=", root.pluginRows.length)
    root.marketplaceHelperPath = String(Qt.resolvedUrl("marketplace-catalog.sh")).replace(/^file:\/\//, "")
    root.updateHelperPath = String(Qt.resolvedUrl("plugin-state.sh")).replace(/^file:\/\//, "")
    root.updateRunnerPath = String(Qt.resolvedUrl("update-helper.sh")).replace(/^file:\/\//, "")
    root.folderLayoutHelperPath = String(Qt.resolvedUrl("plugin-folder-layout.py")).replace(/^file:\/\//, "")
    root.autoCheckCoordinatorPath = String(Qt.resolvedUrl("auto-check-coordinator.sh")).replace(/^file:\/\//, "")
    // The plugin list and marketplace catalog are not loaded here: the bar
    // builds one hidden instance of this panel per monitor at shell start,
    // and open() loads both anyway. The update badge only needs the status
    // files below, so nothing visible depends on pre-warming.
    Qt.callLater(function() { updateStatusFile.reload(); installStatusFile.reload() })
    // A toggle/move/remove rewrites shell.json, and the bar rebuilds every
    // widget on every monitor in response — including this panel's own
    // Loader, which destroys the open instance. Consume a pending reopen
    // flag (state file) so the fresh instance reopens itself.
    keepOpenFlagRead.running = true
  }

  // Mark the panel to reopen after the bar rebuild that this action is
  // about to trigger. Call before any registry write from panel UI.
  // The flag lives in a state file: instance properties cannot survive the
  // rebuild, and the shell object rejects dynamic properties.
  function keepOpenAcrossRebuild() {
    keepOpenFlagWrite.command = ["python3", root.runtimeStatePath, "reopen-write",
      root.layoutPageOpen ? "layout" : "main",
      JSON.stringify({
        scrollY: pluginList.contentY,
        searchText: root.searchText,
        filterMode: root.filterMode,
        filterKind: root.filterKind
      })]
    keepOpenFlagWrite.running = true
  }

  // State-file flag backing keepOpenAcrossRebuild. Two one-shot Processes
  // (write before the action, consume on fresh load) because plain file IO
  // from QML JS is intentionally unavailable in Quickshell.
  Process {
    id: keepOpenFlagWrite
  }

  Process {
    id: keepOpenFlagRead
    command: ["python3", root.runtimeStatePath, "reopen-read"]
    stdout: StdioCollector { id: keepOpenState; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        keepOpenRetries = 0
        var lines = String(keepOpenState.text).split("\n")
        var restoreLayout = lines[0].trim() === "layout"
        var view = {}
        try { view = JSON.parse(lines[1] || "{}") } catch (e) {}
        Qt.callLater(function() {
          if (typeof view.filterMode === "number") root.filterMode = view.filterMode
          if (typeof view.filterKind === "string") root.filterKind = view.filterKind
          if (typeof view.searchText === "string") root.searchText = view.searchText
          root.pendingScrollY = typeof view.scrollY === "number" ? view.scrollY : -1
          root.open()
          root.layoutPageOpen = restoreLayout
          scrollRestore.restart()
        })
      } else if (keepOpenRetries < 4) {
        // The flag write races the rebuild: the fresh instance can load
        // before the touch lands. Retry briefly before giving up.
        keepOpenRetries++
        keepOpenRetry.restart()
      }
    }
  }

  property int keepOpenRetries: 0
  property real pendingScrollY: -1

  property var pasteApply: null

  function pasteIntoField(apply) {
    if (searchPaste.running) return
    searchPasteGen++
    searchPaste.gen = searchPasteGen
    root.pasteApply = apply
    searchPaste.running = true
  }

  function pasteIntoSearch() {
    root.pasteIntoField(function(text) {
      if (!root.opened || !searchField.activeFocus) return
      if (searchField.selectionEnd > searchField.selectionStart)
        searchField.remove(searchField.selectionStart, searchField.selectionEnd)
      searchField.insert(searchField.cursorPosition, text)
    })
  }

  property int searchPasteGen: 0

  // Native Qt Quick paste does an unbounded synchronous Wayland read, so a
  // hostile clipboard owner can stall the shell. Read with a size/time cap.
  Process {
    id: searchPaste
    property int gen: 0
    command: ["python3", root.runtimeStatePath, "paste"]
    stdout: StdioCollector { id: searchPasteOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (searchPaste.gen !== root.searchPasteGen || !root.opened) return
      if (exitCode !== 0) return
      var text = String(searchPasteOut.text || "")
      if (text === "") return
      if (typeof root.pasteApply === "function") root.pasteApply(text)
    }
  }

  // The list fills asynchronously after a rebuild, so retry until it is tall
  // enough to hold the saved scroll offset.
  Timer {
    id: scrollRestore
    interval: 120
    repeat: true
    property int tries: 0
    onTriggered: {
      if (root.pendingScrollY < 0) { stop(); return }
      var max = Math.max(0, pluginList.contentHeight - pluginList.height)
      if (pluginList.count > 0 && (max >= root.pendingScrollY || tries >= 15)) {
        pluginList.contentY = Math.min(root.pendingScrollY, max)
        root.pendingScrollY = -1
        tries = 0
        stop()
      } else tries++
    }
  }

  Timer {
    id: keepOpenRetry
    interval: 150
    repeat: false
    onTriggered: {
      if (!keepOpenFlagRead.running) keepOpenFlagRead.running = true
    }
  }

  // ------------------------------------------------------------- open / close

  function open() {
    refreshPlugins()
    // Pick up verification changes while retaining cached badges during the fetch.
    fetchMarketplace()
    root.refreshBarLayout()
    root.controller.show()
    Qt.callLater(function() {
      if (root.opened) root.primeFocus()
    })
  }

  function close() {
    root.searchPasteGen++
    root.pasteApply = null
    if (searchPaste.running) searchPaste.running = false
    root.shortcutDialogOpen = false
    root.stopShortcutCapture()
    root.installDialogOpen = false
    root.settingsPageOpen = false
    root.updatesPageOpen = false
    root.shortcutsPageOpen = false
    root.layoutPageOpen = false
    root.removeConfirmOpen = false
    root.restartConfirmOpen = false
    root.removeSelectMode = false
    root.removeSelection = {}
    root.closeRowMenu()
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }


  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  // Keyboard focus lands in the search field so the panel can be typed into
  // the moment it opens. A retry covers the brief window where the layer
  // negotiates focus before the field can grab it.
  function primeFocus() {
    if (searchField) searchField.forceActiveFocus()
    focusRetry.restart()
  }

  Timer {
    id: focusRetry
    interval: 120
    repeat: false
    onTriggered: {
      if (root.opened && searchField) searchField.forceActiveFocus()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    // Four drop columns need more room, while the fitted width remains capped
    // by the available screen width in KeyboardPanel.
    contentWidth: panel.fittedContentWidth(Style.space(700))
    contentHeight: panel.fittedContentHeight(Style.space(720))

    // ------------------------------------------------------------------- content

    // Persistent app header: sits above every page (main, updates, remove).
    // Plain Item (no background rect) so the popup card background renders once.
    Item {
      id: appHeader
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.right: parent.right
      height: appHeaderColumn.implicitHeight + Style.space(16)
      z: 6000

      ColumnLayout {
        id: appHeaderColumn
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: Style.space(8)
        anchors.leftMargin: Style.space(16)
        anchors.rightMargin: Style.space(16)
        anchors.bottomMargin: Style.space(8)
        spacing: Style.space(2)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(14)

          Text {
            id: appHeaderIcon
            Layout.preferredWidth: Style.space(44)
            Layout.preferredHeight: Style.space(44)
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: root.iconFor("io.github.fross100.omaplug") || "\udb85\udcd9"
            color: root.contentForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.space(34)
            font.bold: true
          }

          ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: Style.space(2)

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              Label {
                text: "OMAPLUG"
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.title * 1.6
                font.bold: true
                Layout.fillWidth: true
              }

              Button {
                focusable: true
                Accessible.role: Accessible.Button
                Accessible.name: text !== "" ? text : tooltipText
                id: marketplaceButton
                text: "\udb86\ude6f  Marketplace"
                tooltipText: "Open the Omarchy plugin marketplace"
                bordered: true
                foreground: root.contentForeground
                accent: Commons.Color.accent
                fontFamily: root.contentFontFamily
                fontSize: Style.font.caption
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(3)
                Layout.alignment: Qt.AlignVCenter
                onClicked: Qt.openUrlExternally("https://plugins.omarchy.org")
              }

              Button {
                focusable: true
                Accessible.role: Accessible.Button
                Accessible.name: text !== "" ? text : tooltipText
                id: restartShellButton
                text: "\uf021  Restart shell"
                tooltipText: "Clear the QML cache and restart the shell so every plugin reloads from source"
                bordered: true
                foreground: root.contentForeground
                accent: Commons.Color.accent
                fontFamily: root.contentFontFamily
                fontSize: Style.font.caption
                horizontalPadding: Style.space(8)
                verticalPadding: Style.space(3)
                Layout.alignment: Qt.AlignVCenter
                onClicked: root.requestRestartShell()
              }
            }

            Label {
              text: root.headerSummary
              textFormat: Text.PlainText
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
              Layout.fillWidth: true
            }
          }
        }
      }
    }

    Item {
      id: panelContent
      anchors.fill: parent
      clip: true
      anchors.topMargin: appHeader.height
      // The overlay pages (updates/settings/layout, z: 5000, below) are full
      // overlays, not children of this Item, so painting/input here would
      // otherwise carry on underneath them - visible through the now
      // background-free pages, and still clickable through any gap the
      // overlay's own MouseArea misses. Hiding this Item outright while any
      // page is open removes both problems at the source instead of only
      // blocking clicks.
      visible: !root.updatesPageOpen && !root.shortcutsPageOpen
        && !root.settingsPageOpen && !root.layoutPageOpen

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        onClicked: {} // swallow
      }

      PanelKeyCatcher {
        id: keyCatcher
        anchors.fill: parent
        blocked: searchField.activeFocus || filterDropdown.popupOpen
        onCloseRequested: root.close()
        onTabRequested: function(direction) { root.switchPanel(direction) }
      }

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(16)
        anchors.bottomMargin: 0
        spacing: Style.space(10)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Label {
            text: "Installed Plugins"
            color: root.contentForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.body
            font.bold: true
            Layout.fillWidth: true
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            text: root.removeSelectMode ? "Done" : "Select"
            tooltipText: "Select plugins to remove"
            enabled: !root.removingPlugin
            foreground: root.contentForeground
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(5)
            onClicked: {
              root.removeSelectMode = !root.removeSelectMode
              if (!root.removeSelectMode) root.removeSelection = {}
            }
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            iconText: "\uf021"
            tooltipText: root.checkingUpdates ? "Checking for updates…" : "Check updates"
            enabled: !root.checkingUpdates && !root.updateDetachedRunning
            foreground: root.checkingUpdates
              ? Commons.Color.muted
              : root.contentForeground
            accent: Commons.Color.accent
            iconSpinning: root.checkingUpdates
            // Keep the glyph's visual center stable while it spins and make
            // the disabled state unmistakable against bright themes.
            iconSize: Style.font.body
            opacity: root.checkingUpdates ? 0.65 : 1
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(5)
            onClicked: {
              root.updatesPageOpen = true
              if (!root.checkingUpdates) root.checkUpdates()
            }
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            iconText: ""
            tooltipText: "Arrange bar layout"
            foreground: root.contentForeground
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(5)
            onClicked: root.layoutPageOpen = true
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: "Keyboard shortcuts"
            iconText: "\uf11c"
            tooltipText: "Keyboard shortcuts"
            foreground: root.contentForeground
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(5)
            onClicked: root.shortcutsPageOpen = true
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            iconText: "󱓖"
            tooltipText: "Install plugin"
            foreground: root.contentForeground
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(5)
            onClicked: root.installDialogOpen = true
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            iconText: "\uf013"
            tooltipText: "Settings"
            foreground: root.contentForeground
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(10)
            verticalPadding: Style.space(5)
            onClicked: root.settingsPageOpen = true
          }
        }

        // Shown instead of stale badges: a failed catalog fetch leaves the
        // last good map in place, so without this the rows would keep
        // presenting outdated verification state as current.
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)
          visible: root.marketplaceFetchFailed

          Label {
            text: "Marketplace unavailable \u2014 verification badges may be stale."
            textFormat: Text.PlainText
            color: Qt.hsla(0.12, 0.75, 0.55, 1)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
            Layout.fillWidth: true
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            text: "Retry"
            tooltipText: "Fetch the marketplace catalog again"
            bordered: true
            enabled: !root.marketplaceFetching
            foreground: root.contentForeground
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(12)
            verticalPadding: Style.space(5)
            onClicked: root.fetchMarketplace()
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Dropdown {
            id: filterDropdown
            Layout.preferredWidth: Style.space(140)
            showLabel: false
            value: String(root.filterMode)
            options: [
              { value: "0", label: "All plugins" },
              { value: "1", label: "Omarchy" },
              { value: "2", label: "Third-party" }
            ]
            foreground: root.contentForeground
            background: root.panelBackground
            popupBorder: Util.alpha(root.contentForeground, 0.2)
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            onChanged: function(v) { root.filterMode = parseInt(v) }
          }

          Dropdown {
            id: kindDropdown
            Layout.preferredWidth: Style.space(130)
            showLabel: false
            value: root.filterKind
            options: root.kindOptions
            foreground: root.contentForeground
            background: root.panelBackground
            popupBorder: Util.alpha(root.contentForeground, 0.2)
            accent: Commons.Color.accent
            fontFamily: root.contentFontFamily
            onChanged: function(v) { root.filterKind = v }
          }

          TextField {
            id: searchField
            Layout.fillWidth: true
            placeholderText: "Search plugins…"
            placeholderTextColor: Util.alpha(root.contentForeground, 0.45)
            foreground: root.contentForeground
            accent: Commons.Color.accent
            font.family: root.contentFontFamily
            text: root.searchText
            onTextChanged: root.searchText = text
            // Replace native paste (unbounded synchronous Wayland read) with
            // the capped reader; accept here so the TextField never sees it.
            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function(event) {
              if ((event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))
                  || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
                event.accepted = true
                root.pasteIntoSearch()
              }
            }
            MouseArea {
              anchors.fill: parent
              z: 1
              acceptedButtons: Qt.MiddleButton
              cursorShape: Qt.IBeamCursor
              onPressed: root.pasteIntoSearch()
            }
            Keys.onEscapePressed: { root.close() }
          }
        }

        ListView {
          id: pluginList
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          spacing: 0
          boundsBehavior: Flickable.StopAtBounds
          boundsMovement: Flickable.StopAtBounds
          model: root.visibleRows
          ScrollBar.vertical: ScrollBar {
            policy: ScrollBar.AsNeeded
            implicitWidth: Style.space(6)
            contentItem: Rectangle {
              implicitWidth: Style.space(6)
              implicitHeight: Style.space(6)
              radius: width / 2
              color: Util.alpha(root.contentForeground, 0.45)
            }
          }

          // Qt's default notch is three text lines, less than one omaplug
          // row. On Wayland a mouse also reports a small pixelDelta, so the
          // notch step comes from angleDelta first; pixelDelta is only the
          // touchpad fallback. Rows vary in height, so the step uses the
          // list's average row height, not a fixed minimum. Discrete notches
          // animate briefly; touchpad deltas stay immediate.
          // Browser-like wheel scrolling for both discrete mice and high-res
          // continuous wheels (e.g. Logitech MX Master). High-res mice report
          // angleDelta in fractional units (e.g. 1..15) without pixelDelta.
          // Scale angleDelta so 120 units (one full notch) scrolls ~4 rows.
          WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function(event) {
              var touchpad = event.device && event.device.type === PointerDevice.TouchPad
              var row = pluginList.count > 0 ? pluginList.contentHeight / pluginList.count : Style.space(81)
              var delta = 0
              if (touchpad && event.pixelDelta.y !== 0) {
                delta = event.pixelDelta.y
              } else if (event.angleDelta.y !== 0) {
                // ~1.15 rows per 120 units (one standard notch)
                delta = (event.angleDelta.y / 120) * (row * 1.15)
              } else if (event.pixelDelta.y !== 0) {
                delta = event.pixelDelta.y * 1.1
              }
              if (delta === 0) return
              pluginList.cancelFlick()
              var limit = Math.max(0, pluginList.contentHeight - pluginList.height)
              var current = pluginScroll.running ? pluginScroll.targetY : pluginList.contentY
              if ((current <= 0 && delta > 0) || (current >= limit && delta < 0)) {
                event.accepted = true
                return
              }
              var targetY = Math.max(0, Math.min(limit, current - delta))
              pluginScroll.targetY = targetY
              pluginScroll.restart()
              event.accepted = true
            }
          }

          SmoothedAnimation {
            id: pluginScroll
            target: pluginList
            property: "contentY"
            property real targetY: pluginList.contentY
            to: targetY
            velocity: -1
            maximumEasingTime: 120
            reversingMode: SmoothedAnimation.Immediate
          }

          delegate: Plugin.Row {
            id: pluginRow

            width: pluginList.width
            rowCount: pluginList.count
            marketplaceEntry: pluginRow.modelData.firstParty
              ? null
              : (root.marketplaceMap[String(pluginRow.modelData.id)] || null)
            marketplaceUnavailable: !pluginRow.modelData.firstParty && root.marketplaceFetchFailed
            localCommit: root.pluginCommits[String(pluginRow.modelData.sourceKey)] || ""
            localDirty: root.pluginDirty[String(pluginRow.modelData.sourceKey)] === true
            localStatusOk: root.pluginStatusOk[String(pluginRow.modelData.sourceKey)] === true
            repoUrl: root.pluginRepos[String(pluginRow.modelData.sourceKey)] || ""
            repoKnown: root.pluginRepos[String(pluginRow.modelData.sourceKey)] !== undefined
            updateState: String(root.updateStates[String(pluginRow.modelData.sourceKey)] || "")
            updateDetail: String(root.updateDetails[String(pluginRow.modelData.sourceKey)] || "")
            removeSelectMode: root.removeSelectMode
            selectedForRemoval: root.removeSelection[pluginRow.modelData.id] === true
            removingPlugin: root.removingPlugin
            pluginEnabled: root.pluginEnabled(pluginRow.modelData.id)
            updateRunning: root.updateDetachedRunning
            updatingId: root.updatingId
            icon: root.iconFor(pluginRow.modelData.id)
            iconFile: root.iconFileFor(pluginRow.modelData.id)
            knownKinds: root.knownKinds
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily

            onRemovalSelectionRequested: function(pluginId) {
              root.toggleRemoveSelection(pluginId)
            }
            onEnabledChangeRequested: function(pluginId, enabled) {
              root.setPluginEnabled(pluginId, enabled)
            }
            onOpenPanelRequested: function(pluginId) {
              Quickshell.execDetached(["omarchy-shell", "shell", "summon", pluginId, "{}"])
              root.close()
            }
            onOpenUrlRequested: function(url) { Qt.openUrlExternally(url) }
            onSourceRequested: function(sourceKey) { root.openPluginRepo(sourceKey) }
            onUpdateRequested: function(sourceKey) { root.updatePlugin(sourceKey) }
            onMenuRequested: function(pluginId, sourceItem, x, y) {
              var point = sourceItem.mapToItem(rowMenuOverlay, x, y)
              root.openRowMenu(pluginId, point.x, point.y)
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true

          spacing: Style.space(8)
          Layout.maximumHeight: implicitHeight
          visible: root.checkingUpdates || root.updateSummary !== ""
            || root.removeSummary !== ""
            || root.moveSummary !== ""
            || (root.removeSelectMode && root.selectedRemoveCount > 0)

          Label {
            visible: root.checkingUpdates || root.updateSummary !== ""
            text: root.checkingUpdates
              ? "Checking plugin updates…"
              : root.updateSummary
            textFormat: Text.PlainText
            color: root.checkingUpdates
              ? Qt.darker(root.contentForeground, 1.5)
              : Style.selectedStateColor(root.contentForeground, Commons.Color.accent)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Label {
            visible: root.removeSummary !== ""
            text: root.removeSummary
            textFormat: Text.PlainText
            color: Style.selectedStateColor(root.contentForeground, Commons.Color.accent)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Label {
            visible: root.moveSummary !== ""
            text: root.moveSummary
            textFormat: Text.PlainText
            color: Style.selectedStateColor(root.contentForeground, Commons.Color.accent)
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Item {
            Layout.fillWidth: true
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            visible: root.removeSelectMode && root.selectedRemoveCount > 0
            text: "Remove selected (" + root.selectedRemoveCount + ")"
            enabled: !root.removingPlugin
            foreground: root.contentForeground
            accent: Commons.Color.urgent
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(12)
            verticalPadding: Style.space(6)
            onClicked: root.removeSelected()
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: text !== "" ? text : tooltipText
            id: updateAllButton
            iconText: "\uf021"
            text: root.updateAllHeaderText
            tooltipText: root.updateAllHeaderTooltip
            bordered: true
            enabled: !root.checkingUpdates && !root.updateDetachedRunning
              && root.bulkUpdateReady
              && (root.bulkUpdateKeys.length > 0 || !root.updateCheckHasRun)
            foreground: root.contentForeground
            accent: Commons.Color.accent
            iconSpinning: root.checkingUpdates || root.updateDetachedRunning
            iconSize: Style.font.body
            fontFamily: root.contentFontFamily
            fontSize: Style.font.bodySmall
            horizontalPadding: Style.space(12)
            verticalPadding: Style.space(5)
            onClicked: root.updateEverything()
          }
        }
      }
    }
    Updates.Page {
      id: updatesPage
      anchors.fill: parent
      z: 5000

      open: root.updatesPageOpen
      topInset: appHeader.height + Style.space(16)
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground
      rows: root.updateCheckRows
      updateStates: root.updateStates
      updateDetails: root.updateDetails
      marketplaceMap: root.marketplaceMap
      localCommits: root.pluginCommits
      localDirty: root.pluginDirty
      localStatusOk: root.pluginStatusOk
      incomingCommits: root.incomingCommits
      marketplaceFetching: root.marketplaceFetching
      marketplaceFetchFailed: root.marketplaceFetchFailed
      checking: root.checkingUpdates
      updateRunning: root.updateDetachedRunning
      updatingAll: root.updatingAll
      pendingCount: root.pendingUpdateCount
      bulkCount: root.bulkUpdateKeys.length
      bulkLabel: root.bulkUpdateLabel
      bulkReady: root.bulkUpdateScope === "all" || !root.marketplaceFetching
      summary: root.updateSummary
      iconFor: root.iconFor
      iconFileFor: root.iconFileFor
      whatsNewUrlFor: root.whatsNewUrlFor

      onCloseRequested: {
        root.updatesPageOpen = false
        Qt.callLater(root.restorePageFocus)
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onOpenUrlRequested: function(url) { root.openExternal(url) }
      onUpdatePluginRequested: function(sourceKey) { root.updatePlugin(sourceKey) }
      onUpdateAllRequested: root.updateAll()
    }

    Shortcuts.Page {
      id: shortcutsPage
      anchors.fill: parent
      z: 5000

      open: root.shortcutsPageOpen
      topInset: appHeader.height + Style.space(16)
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground
      rows: root.shortcutRows
      shortcuts: root.pluginShortcuts
      loading: root.shortcutsLoading
      errorText: root.shortcutsError
      knownKinds: root.knownKinds
      iconFor: root.iconFor
      iconFileFor: root.iconFileFor
      pasteIntoField: function(apply) { root.pasteIntoField(apply) }

      onCloseRequested: {
        root.shortcutsPageOpen = false
        Qt.callLater(root.restorePageFocus)
      }
      onShortcutRequested: function(pluginId, name) { root.openShortcut(pluginId, name) }
      onRefreshRequested: root.refreshShortcuts()
    }

    Settings.Page {
      id: settingsPage
      anchors.fill: parent
      z: 5000
      open: root.settingsPageOpen
      topInset: appHeader.height + Style.space(16)
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      pluginVersion: root.pluginVersion
      panelBackground: root.panelBackground
      menuEnabled: root.menuEntryEnabled
      menuBusy: menuEntryProcess.running
      menuStatus: root.menuEntryStatus
      autoCheckEnabled: root.autoCheckEnabled
      autoCheckIntervalHours: root.autoCheckIntervalHours
      settingsBusy: autoCheckSettingsProcess.running
      bulkUpdateScope: root.bulkUpdateScope
      onBulkUpdateScopeRequested: function(value) {
        if (["verified", "pending", "all"].indexOf(value) >= 0)
          root.persistAutoCheckSetting({ bulkUpdateScope: value })
      }
      onCloseRequested: {
        root.settingsPageOpen = false
        Qt.callLater(root.restorePageFocus)
      }
      onMenuEnabledRequested: function(value) { root.changeMenuEntry(value ? "enable" : "disable") }
      onAutoCheckEnabledRequested: function(value) { root.setAutoCheckEnabled(value) }
      onAutoCheckIntervalRequested: function(hours) { root.setAutoCheckIntervalHours(hours) }
      onOpenUrlRequested: function(url) { root.openExternal(url) }
    }

    Arrange.Page {
      id: layoutPage
      anchors.fill: parent
      anchors.topMargin: appHeader.height
      z: 5000

      open: root.layoutPageOpen
      sections: root.barLayoutSections
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground

      onCloseRequested: {
        root.layoutPageOpen = false
        Qt.callLater(root.restorePageFocus)
      }
      onDropRequested: function(pluginId, section, index) {
        root.moveWidgetToPosition(pluginId, section, index)
      }
    }


    Plugin.ContextMenu {
      id: rowMenuOverlay
      anchors.fill: parent
      z: 12000

      open: root.rowMenuOpen
      plugin: root.rowMenuPlugin()
      pluginEnabled: rowMenuOverlay.plugin ? root.pluginEnabled(rowMenuOverlay.plugin.id) : false
      repoKnown: rowMenuOverlay.plugin
        && rowMenuOverlay.plugin.sourceKey !== ""
        && root.pluginRepos[rowMenuOverlay.plugin.sourceKey] !== undefined
      updateState: rowMenuOverlay.plugin
        ? String(root.updateStates[rowMenuOverlay.plugin.sourceKey] || "")
        : ""
      updateRunning: root.updateDetachedRunning
      requestedPosition: root.rowMenuPos
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground
      canMove: rowMenuOverlay.plugin ? root.canMoveWidget(rowMenuOverlay.plugin.id) : false
      currentSection: rowMenuOverlay.plugin ? root.barSectionFor(rowMenuOverlay.plugin.id) : ""
      moveSections: root.widgetSections

      onCloseRequested: root.closeRowMenu()
      onEnabledChangeRequested: function(pluginId, enabled) {
        root.setPluginEnabled(pluginId, enabled)
      }
      onSourceRequested: function(sourceKey) { root.openPluginRepo(sourceKey) }
      onUpdateRequested: function(sourceKey) { root.updatePlugin(sourceKey) }
      onRemovalRequested: function(pluginId) { root.removePlugin(pluginId) }
      onMoveRequested: function(pluginId, section) { root.moveWidgetToSection(pluginId, section) }
      onShortcutRequested: function(pluginId, name) { root.openShortcut(pluginId, name) }
    }

    Dialogs.Shortcut {
      anchors.fill: parent
      z: 13000
      open: root.shortcutDialogOpen
      running: shortcutProcess.running
      pluginName: root.shortcutPluginName
      savedShortcut: root.shortcutSaved
      pendingShortcut: root.shortcutPending
      result: root.shortcutResult
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground
      onCloseRequested: {
        root.shortcutDialogOpen = false
      }
      onActionRequested: function(action, combination) { root.runShortcutAction(action, combination) }
    }

    Dialogs.Confirm {
      anchors.fill: parent
      z: 7000

      open: root.removeConfirmOpen
      title: root.removePending.length > 1
        ? "Remove " + root.removePending.length + " plugins?"
        : "Remove this plugin?"
      message: root.removePending.length > 1
        ? "The selected plugins will be deleted from your config. This cannot be undone."
        : "\"" + (root.removePending.length === 1 ? root.removePending[0] : "") + "\" will be deleted from your config. This cannot be undone."
      confirmText: "Remove"
      dismissEnabled: !root.removingPlugin
      borderColor: Commons.Color.urgent
      confirmForeground: Commons.Color.urgent
      confirmAccent: Commons.Color.urgent
      confirmBordered: true
      titleWrapMode: Text.WordWrap
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground

      onCancelRequested: root.cancelRemove()
      onConfirmRequested: root.confirmRemove()
    }

    Dialogs.Confirm {
      anchors.fill: parent
      z: 7000

      open: root.restartConfirmOpen
      title: "Restart the shell?"
      message: "The shell (and this panel) will restart so every plugin reloads from source. This fixes plugins that still run stale compiled QML. Unsaved panel state will be lost."
      confirmText: "Restart"
      confirmBordered: true
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground

      onCancelRequested: root.cancelRestartShell()
      onConfirmRequested: root.confirmRestartShell()
    }

    Dialogs.Review {
      anchors.fill: parent
      z: 10000

      open: root.installDialogOpen
      running: root.installRunning
      failed: root.installFailed
      result: root.installResult
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground
      runtimeStatePath: root.runtimeStatePath

      onCloseRequested: root.installDialogOpen = false
      onInstallRequested: function(rawUrl) { root.requestInstall(rawUrl) }
    }

    Dialogs.Confirm {
      anchors.fill: parent
      z: 11000

      open: root.installConfirmOpen
      title: "Install plugin?"
      message: "Review the source before enabling this plugin. It will be installed disabled."
      confirmText: "Install"
      confirmAccent: Commons.Color.urgent
      confirmForeground: Commons.Color.urgent
      maximumWidth: Style.space(380)
      titleWrapMode: Text.WordWrap
      pluginName: root.installReviewEntry() ? (root.installReviewEntry().name || root.installPendingUrl.split("/").pop()) : root.installPendingUrl.split("/").pop()
      pluginVersion: ""
      versionComparison: "\udb86\ude6f " + (root.installReviewEntry() ? String(root.installReviewEntry().version || "Unknown") : "Not listed")
        + "    \uf09b " + (reviewProcess.running ? "Checking…" : String(root.reviewRepository.version || "Unavailable"))
      reviewNote: reviewProcess.running || root.marketplaceFetching ? "Checking the latest repository and Marketplace details…"
        : root.reviewVerificationStatus() === "Update Unverified" ? "The repository code is not covered by the current Marketplace verification, even if the versions match."
        : root.reviewVerificationStatus() === "Unable to check" ? "Could not confirm whether the repository matches the verified Marketplace code."
        : ""
      confirmEnabled: !reviewProcess.running && !root.marketplaceFetching
      pluginDescription: root.installReviewEntry() ? String(root.installReviewEntry().description || "") : ""
      pluginIcon: root.installReviewEntry() ? String(root.installReviewEntry().icon || "") : ""
      marketplaceListed: root.installReviewEntry() !== null
      marketplaceStatus: root.reviewVerificationStatus()
      sourceUrl: root.installPendingUrl
      marketplaceUrl: root.installReviewEntryId() !== "" ? "https://plugins.omarchy.org/plugin.html?id=" + encodeURIComponent(root.installReviewEntryId()) : ""
      alreadyInstalled: root.installAlreadyInstalled()
      foreground: root.contentForeground
      fontFamily: root.contentFontFamily
      panelBackground: root.panelBackground

      onCancelRequested: root.cancelInstallConfirm()
      onConfirmRequested: root.installPlugin()
      onSourceRequested: function(url) { Qt.openUrlExternally(url) }
      onMarketplaceRequested: function(url) { Qt.openUrlExternally(url) }
    }
  }
}
