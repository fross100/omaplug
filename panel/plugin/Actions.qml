pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui

ColumnLayout {
  id: actions

  required property var plugin
  required property bool pluginEnabled
  required property bool repoKnown
  required property string updateState
  required property bool updateRunning
  required property string updatingId
  required property color foreground
  required property string fontFamily

  signal enabledChangeRequested(bool enabled)
  signal openPanelRequested(string pluginId)
  signal sourceRequested(string sourceKey)
  signal updateRequested(string sourceKey)
  signal menuRequested(var sourceItem, real x, real y)

  readonly property bool showSourceRow: plugin.updatable && repoKnown
  readonly property int menuWidth: toggle.trackHeight
  readonly property int sourceWidth: toggle.implicitWidth + Style.space(6) + actions.menuWidth

  Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
  spacing: Style.space(4)

  RowLayout {
    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
    spacing: Style.space(6)

    // Active bar options cannot be disabled directly. Their reduced opacity
    // mirrors the native-toggle guard while still allowing disabled plugins
    // to be enabled from this row.
    // ToggleSwitch supplies the focus ring, knob transition and clickable
    // track; the keyboard and Accessible bindings make it a real checkbox.
    ToggleSwitch {
      id: toggle

      readonly property bool canToggle: actions.plugin.canDisable || !checked

      checked: actions.pluginEnabled
      interactive: toggle.canToggle
      hasCursor: toggle.activeFocus
      foreground: actions.foreground
      accent: Commons.Color.accent
      opacity: toggle.canToggle ? 1 : 0.4
      Layout.alignment: Qt.AlignVCenter
      activeFocusOnTab: toggle.canToggle
      Accessible.role: Accessible.CheckBox
      Accessible.name: (toggle.checked ? "Disable " : "Enable ")
        + (actions.plugin.name || actions.plugin.id)
      Accessible.description: toggle.checked ? "Plugin is enabled" : "Plugin is disabled"
      Accessible.checkable: true
      Accessible.checked: toggle.checked
      Accessible.focusable: toggle.canToggle

      function trigger() {
        if (!toggle.canToggle) return
        Qt.callLater(function() { actions.enabledChangeRequested(!toggle.checked) })
      }

      onToggled: toggle.trigger()
      Keys.onSpacePressed: toggle.trigger()
      Keys.onReturnPressed: toggle.trigger()
      Keys.onEnterPressed: toggle.trigger()
    }

    Button {
      id: openButton

      readonly property bool hasPanel: {
        var kinds = actions.plugin.kinds
        if (!kinds) return false
        if (typeof kinds === "string") return kinds.indexOf("panel") !== -1
        for (var i = 0; i < kinds.length; i++) {
          if (kinds[i] === "panel") return true
        }
        return false
      }

      visible: actions.pluginEnabled && hasPanel
      tooltipText: "Open plugin panel"
      text: "OPEN"
      bordered: true
      borderSpec: openButton.hot ? Border.none()
        : Border.controlSpec("normal", openButton.foreground, Commons.Color.accent)
      foreground: actions.foreground
      accent: Commons.Color.accent
      fontFamily: actions.fontFamily
      fontSize: Style.font.caption
      iconSize: Style.font.caption
      horizontalPadding: Style.space(4)
      verticalPadding: Style.space(3)
      Layout.preferredWidth: actions.menuWidth * 2.5
      Layout.minimumWidth: actions.menuWidth * 2.5
      Layout.maximumWidth: actions.menuWidth * 2.5
      Layout.preferredHeight: actions.menuWidth
      Layout.minimumHeight: actions.menuWidth
      Layout.maximumHeight: actions.menuWidth
      Layout.alignment: Qt.AlignVCenter
      foreground: actions.foreground
      focusable: true
      Accessible.role: Accessible.Button
      Accessible.name: "Open " + (actions.plugin.name || actions.plugin.id) + " panel"
      onClicked: actions.openPanelRequested(actions.plugin.id)
    }

    Button {
      id: menuButton

      iconText: "\uf142"
      tooltipText: "More actions"
      visible: !actions.plugin.firstParty
      bordered: true
      borderSpec: menuButton.hot ? Border.none()
        : Border.controlSpec("normal", menuButton.foreground, Commons.Color.accent)
      foreground: actions.foreground
      accent: Commons.Color.accent
      fontFamily: actions.fontFamily
      fontSize: Style.font.bodySmall
      horizontalPadding: 0
      verticalPadding: Style.space(3)
      Layout.preferredWidth: actions.menuWidth
      Layout.minimumWidth: actions.menuWidth
      Layout.maximumWidth: actions.menuWidth
      Layout.preferredHeight: actions.menuWidth
      Layout.minimumHeight: actions.menuWidth
      Layout.maximumHeight: actions.menuWidth
      Layout.alignment: Qt.AlignVCenter
      focusable: true
      Accessible.role: Accessible.Button
      Accessible.name: "More actions for " + (actions.plugin.name || actions.plugin.id)
      onClicked: actions.menuRequested(menuButton, 0, menuButton.height)
    }
  }

  RowLayout {
    visible: actions.showSourceRow
    Layout.preferredWidth: actions.sourceWidth
    Layout.minimumWidth: actions.sourceWidth
    Layout.maximumWidth: actions.sourceWidth
    Layout.alignment: Qt.AlignRight
    spacing: Style.space(6)

    Button {
      id: sourceButton

      visible: actions.plugin.updatable && actions.repoKnown
      tooltipText: "Open plugin repository"
      text: "SOURCE \uDB85\uDD94"
      bordered: true
      borderSpec: sourceButton.hot ? Border.none()
        : Border.controlSpec("normal", sourceButton.foreground, Commons.Color.accent)
      foreground: actions.foreground
      accent: Commons.Color.accent
      fontFamily: actions.fontFamily
      fontSize: Style.font.caption
      iconSize: Style.font.caption
      horizontalPadding: 0
      verticalPadding: Style.space(3)
      Layout.fillWidth: true
      focusable: true
      Accessible.role: Accessible.Button
      Accessible.name: "Open source repository for " + (actions.plugin.name || actions.plugin.id)
      onClicked: actions.sourceRequested(actions.plugin.sourceKey)
    }
  }
}
