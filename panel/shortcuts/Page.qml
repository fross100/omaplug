pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "../Presentation.js" as Presentation
import "../plugin" as Plugin

Item {
  id: page

  required property bool open
  required property real topInset
  required property color foreground
  required property string fontFamily
  required property color panelBackground
  required property var rows
  required property var shortcuts
  required property bool loading
  required property string errorText
  required property var knownKinds
  required property var iconFor
  required property var iconFileFor
  required property var pasteIntoField

  property int filterMode: 0
  property string filterKind: ""
  property string searchText: ""

  signal closeRequested
  signal shortcutRequested(string pluginId, string pluginName)
  signal refreshRequested

  visible: open
  onOpenChanged: if (open) Qt.callLater(page.focusPage)

  function focusPage() {
    if (page.open) shortcutsKeys.forceActiveFocus()
  }

  readonly property int assignedCount: {
    var count = 0
    for (var i = 0; i < page.rows.length; i++) {
      if (page.shortcutFor(page.rows[i].id) !== "") count++
    }
    return count
  }

  readonly property var kindOptions: {
    var present = {}
    for (var i = 0; i < page.rows.length; i++) {
      var parts = String(page.rows[i].kinds || "").split(",")
      for (var j = 0; j < parts.length; j++) {
        var kind = parts[j].trim()
        if (kind !== "") present[kind] = true
      }
    }
    var options = [{ value: "", label: "All types" }]
    for (var k = 0; k < page.knownKinds.length; k++) {
      var value = page.knownKinds[k].value
      if (present[value] === true)
        options.push({ value: value, label: page.knownKinds[k].label })
    }
    return options
  }

  readonly property var filteredRows: {
    var query = page.searchText.trim().toLowerCase()
    var out = []
    for (var i = 0; i < page.rows.length; i++) {
      if (page.rowMatchesFilter(page.rows[i], query))
        out.push(page.rows[i])
    }
    return out
  }

  function rowMatchesFilter(p, query) {
    if (page.filterMode === 1 && !p.firstParty) return false
    if (page.filterMode === 2 && p.firstParty) return false
    if (page.filterKind !== "") {
      var kinds = String(p.kinds || "").split(",")
      var kindMatch = false
      for (var i = 0; i < kinds.length; i++) {
        if (kinds[i].trim() === page.filterKind) {
          kindMatch = true
          break
        }
      }
      if (!kindMatch) return false
    }
    if (query === "") return true
    return String(p.name || "").toLowerCase().indexOf(query) !== -1
      || String(p.description || "").toLowerCase().indexOf(query) !== -1
      || String(p.id || "").toLowerCase().indexOf(query) !== -1
      || String(p.author || "").toLowerCase().indexOf(query) !== -1
      || String(p.basedOnAuthor || "").toLowerCase().indexOf(query) !== -1
      || String(p.kinds || "").toLowerCase().indexOf(query) !== -1
      || page.shortcutFor(p.id).toLowerCase().indexOf(query) !== -1
  }

  function shortcutFor(id) {
    return String((page.shortcuts || {})[String(id)] || "")
  }

  function pasteIntoSearch() {
    page.pasteIntoField(function(text) {
      if (!page.open || !shortcutSearchField.activeFocus) return
      if (shortcutSearchField.selectionEnd > shortcutSearchField.selectionStart)
        shortcutSearchField.remove(shortcutSearchField.selectionStart, shortcutSearchField.selectionEnd)
      shortcutSearchField.insert(shortcutSearchField.cursorPosition, text)
    })
  }

  MouseArea { anchors.fill: parent }

  PanelKeyCatcher {
    id: shortcutsKeys
    anchors.fill: parent
    blocked: shortcutSearchField.activeFocus
      || shortcutFilterDropdown.popupOpen || shortcutKindDropdown.popupOpen
    onCloseRequested: page.closeRequested()
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: Style.space(16)
    anchors.topMargin: page.topInset
    spacing: Style.space(10)

    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(8)

      Label {
        text: "\uf11c  Keyboard shortcuts"
        textFormat: Text.PlainText
        color: page.foreground
        font.family: page.fontFamily
        font.pixelSize: Style.font.body
        font.bold: true
        Layout.fillWidth: true
      }

      Button {
        focusable: true
        Accessible.role: Accessible.Button
        Accessible.name: "Refresh keyboard shortcuts"
        text: "Refresh"
        enabled: !page.loading
        foreground: page.foreground
        accent: Commons.Color.accent
        fontFamily: page.fontFamily
        fontSize: Style.font.bodySmall
        horizontalPadding: Style.space(10)
        verticalPadding: Style.space(5)
        onClicked: page.refreshRequested()
      }

      Button {
        focusable: true
        Accessible.role: Accessible.Button
        Accessible.name: "Back to plugin list"
        text: "Back"
        foreground: page.foreground
        accent: Commons.Color.accent
        fontFamily: page.fontFamily
        fontSize: Style.font.bodySmall
        horizontalPadding: Style.space(10)
        verticalPadding: Style.space(5)
        onClicked: page.closeRequested()
      }
    }

    Label {
      Layout.fillWidth: true
      text: "Choose a plugin to set or change its keyboard shortcut. Shortcuts are saved in Hyprland's bindings.lua."
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Qt.darker(page.foreground, 1.5)
      font.family: page.fontFamily
      font.pixelSize: Style.font.caption
    }

    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(6)

      Dropdown {
        id: shortcutFilterDropdown
        Layout.preferredWidth: Style.space(140)
        showLabel: false
        value: String(page.filterMode)
        options: [
          { value: "0", label: "All plugins" },
          { value: "1", label: "Omarchy" },
          { value: "2", label: "Third-party" }
        ]
        foreground: page.foreground
        background: page.panelBackground
        popupBorder: Util.alpha(page.foreground, 0.2)
        accent: Commons.Color.accent
        fontFamily: page.fontFamily
        onChanged: function(v) { page.filterMode = parseInt(v) }
      }

      Dropdown {
        id: shortcutKindDropdown
        Layout.preferredWidth: Style.space(130)
        showLabel: false
        value: page.filterKind
        options: page.kindOptions
        foreground: page.foreground
        background: page.panelBackground
        popupBorder: Util.alpha(page.foreground, 0.2)
        accent: Commons.Color.accent
        fontFamily: page.fontFamily
        onChanged: function(v) { page.filterKind = v }
      }

      TextField {
        id: shortcutSearchField
        Layout.fillWidth: true
        placeholderText: "Search plugins…"
        placeholderTextColor: Util.alpha(page.foreground, 0.45)
        foreground: page.foreground
        accent: Commons.Color.accent
        font.family: page.fontFamily
        text: page.searchText
        onTextChanged: page.searchText = text
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if ((event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))
              || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
            event.accepted = true
            page.pasteIntoSearch()
          }
        }
        MouseArea {
          anchors.fill: parent
          z: 1
          acceptedButtons: Qt.MiddleButton
          cursorShape: Qt.IBeamCursor
          onPressed: page.pasteIntoSearch()
        }
        Keys.onEscapePressed: function(event) {
          event.accepted = true
          if (page.searchText !== "") page.searchText = ""
          else page.closeRequested()
        }
      }
    }

    Label {
      Layout.fillWidth: true
      text: page.loading ? "Loading shortcuts…"
        : page.errorText !== "" ? page.errorText
        : page.assignedCount + " assigned · " + page.filteredRows.length
          + (page.filteredRows.length === page.rows.length
            ? " plugin" + (page.rows.length === 1 ? "" : "s")
            : " of " + page.rows.length + " plugin" + (page.rows.length === 1 ? "" : "s"))
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      visible: page.loading || page.errorText !== "" || page.rows.length > 0
      color: page.errorText !== "" && !page.loading
        ? Commons.Color.urgent
        : Qt.darker(page.foreground, 1.5)
      font.family: page.fontFamily
      font.pixelSize: Style.font.caption
    }

    ListView {
      id: shortcutList
      Layout.fillWidth: true
      Layout.fillHeight: true
      clip: true
      spacing: Style.space(4)
      boundsBehavior: Flickable.StopAtBounds
      boundsMovement: Flickable.StopAtBounds
      visible: page.filteredRows.length > 0
      model: page.filteredRows

      ScrollBar.vertical: ScrollBar {
        policy: ScrollBar.AsNeeded
        implicitWidth: Style.space(6)
        contentItem: Rectangle {
          implicitWidth: Style.space(6)
          implicitHeight: Style.space(6)
          radius: width / 2
          color: Util.alpha(page.foreground, 0.45)
        }
      }

      delegate: Rectangle {
        id: row

        required property var modelData
        required property int index

        readonly property string shortcut: page.shortcutFor(modelData.id)
        readonly property bool assigned: shortcut !== ""

        width: shortcutList.width
        height: Math.max(Style.space(62), rowContent.implicitHeight + Style.space(20))
        radius: Style.cornerRadius > 0 ? Style.cornerRadius : 4
        color: hover.hovered
          ? Style.hoverFillFor(page.foreground, Commons.Color.accent)
          : "transparent"

        RowLayout {
          id: rowContent
          anchors.fill: parent
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          anchors.topMargin: Style.space(8)
          anchors.bottomMargin: Style.space(8)
          spacing: Style.space(10)

          Rectangle {
            Layout.preferredWidth: Style.space(28)
            Layout.preferredHeight: Style.space(28)
            Layout.alignment: Qt.AlignVCenter
            radius: 6
            clip: true
            color: Presentation.iconColor(row.modelData.name)

            Plugin.IconGlyph {
              visible: !ownIcon.visible
              text: page.iconFor(row.modelData.id)
                || row.modelData.name.trim().charAt(0).toUpperCase()
              font.family: page.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Plugin.IconImage {
              id: ownIcon
              path: page.iconFileFor(row.modelData.id)
            }
          }

          ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: 0
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            spacing: Style.space(2)

            Label {
              text: row.modelData.name || row.modelData.id
              textFormat: Text.PlainText
              color: page.foreground
              font.family: page.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
              elide: Label.ElideRight
              Layout.fillWidth: true
            }

            Label {
              text: Presentation.kindLabel(row.modelData.kinds, page.knownKinds)
              textFormat: Text.PlainText
              visible: text !== ""
              color: Qt.darker(page.foreground, 2.0)
              font.family: page.fontFamily
              font.pixelSize: Style.font.caption
              elide: Label.ElideRight
              Layout.fillWidth: true
            }
          }

          Rectangle {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: shortcutLabel.implicitWidth + Style.space(16)
            implicitHeight: Style.space(24)
            radius: height / 2
            color: row.assigned
              ? Util.alpha(Commons.Color.accent, 0.18)
              : Util.alpha(page.foreground, 0.06)
            border.width: 1
            border.color: row.assigned
              ? Util.alpha(Commons.Color.accent, 0.5)
              : Util.alpha(page.foreground, 0.15)

            Label {
              id: shortcutLabel
              anchors.centerIn: parent
              text: row.assigned ? row.shortcut : "Unassigned"
              textFormat: Text.PlainText
              color: row.assigned ? Commons.Color.accent : Qt.darker(page.foreground, 1.8)
              font.family: page.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: row.assigned
            }
          }

          Button {
            focusable: true
            Accessible.role: Accessible.Button
            Accessible.name: (row.assigned ? "Change shortcut for " : "Set shortcut for ")
              + (row.modelData.name || row.modelData.id)
            text: row.assigned ? "Change" : "Set shortcut"
            bordered: true
            borderSpec: Border.controlSpec("normal", foreground, Commons.Color.accent)
            foreground: page.foreground
            accent: Commons.Color.accent
            fontFamily: page.fontFamily
            fontSize: Style.font.caption
            horizontalPadding: Style.space(8)
            verticalPadding: Style.space(3)
            Layout.alignment: Qt.AlignVCenter
            onClicked: page.shortcutRequested(row.modelData.id, row.modelData.name || row.modelData.id)
          }
        }

        HoverHandler {
          id: hover
        }

        Rectangle {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.leftMargin: Style.space(10)
          anchors.rightMargin: Style.space(10)
          height: 1
          color: Qt.rgba(page.foreground.r, page.foreground.g, page.foreground.b, 0.12)
        }
      }
    }

    Label {
      Layout.fillWidth: true
      visible: page.filteredRows.length === 0 && !page.loading && page.errorText === ""
      text: page.rows.length === 0
        ? "No enabled plugins can use keyboard shortcuts. Enable a bar widget, panel, overlay, or menu plugin first."
        : "No plugins match your filter or search."
      textFormat: Text.PlainText
      wrapMode: Text.WordWrap
      color: Qt.darker(page.foreground, 1.5)
      font.family: page.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }
}
