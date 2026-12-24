pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Rectangle {
  id: dialog
  required property bool open
  required property bool running
  required property string pluginName
  required property string savedShortcut
  required property string pendingShortcut
  required property string result
  required property color foreground
  required property string fontFamily
  required property color panelBackground
  signal closeRequested
  signal actionRequested(string action, string combination)
  property string capturedShortcut: ""
  visible: open
  color: Util.alpha("black", 0.6)
  focus: true
  Keys.priority: Keys.BeforeItem
  Keys.onEscapePressed: function(event) {
    if (!dialog.running) {
      dialog.closeRequested()
      event.accepted = true
    }
  }
  onOpenChanged: if (open) {
    capturedShortcut = ""
    Qt.callLater(function() { if (dialog.open) captureBox.forceActiveFocus() })
  }
  onRunningChanged: if (open && !running) Qt.callLater(function() {
    if (dialog.open && !dialog.running) captureBox.forceActiveFocus()
  })
  onSavedShortcutChanged: if (savedShortcut === "") capturedShortcut = ""

  ShortcutInhibitor {
    id: shortcutInhibitor
    window: dialog.QsWindow.window
    enabled: dialog.open && captureBox.activeFocus
  }
  MouseArea { anchors.fill: parent; onClicked: if (!dialog.running) dialog.closeRequested() }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(parent.width - Style.space(32), Style.space(420))
    height: content.implicitHeight + Style.space(32)
    color: dialog.panelBackground
    radius: Style.cornerRadius
    border.width: 1
    border.color: Util.alpha(dialog.foreground, 0.3)
    MouseArea { anchors.fill: parent }
    ColumnLayout {
      id: content
      anchors.fill: parent
      anchors.margins: Style.space(16)
      spacing: Style.space(10)
      Label {
        text: "Shortcut for " + dialog.pluginName
        textFormat: Text.PlainText
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: dialog.foreground
        font.family: dialog.fontFamily
        font.pixelSize: Style.font.body
        font.bold: true
      }
      Label {
        text: "Press a shortcut to check it. Available shortcuts save automatically; conflicts can be replaced."
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: dialog.foreground
        font.family: dialog.fontFamily
        font.pixelSize: Style.font.caption
      }
      Rectangle {
        id: captureBox
        Layout.fillWidth: true
        Layout.preferredHeight: Style.space(56)
        radius: Style.cornerRadius
        color: Util.alpha(dialog.foreground, 0.06)
        border.color: activeFocus ? Commons.Color.accent : Util.alpha(dialog.foreground, 0.3)
        border.width: 1
        activeFocusOnTab: true
        property int heldKey: 0
        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          event.accepted = true
          if (event.key === Qt.Key_Escape && event.modifiers === Qt.NoModifier) {
            if (!dialog.running) dialog.closeRequested()
            return
          }
          if (dialog.running || event.isAutoRepeat || captureBox.heldKey || !shortcutInhibitor.active) return
          var key = ""
          var shiftedSymbol = false
          if (event.key >= Qt.Key_A && event.key <= Qt.Key_Z)
            key = String.fromCharCode(event.key)
          else if (event.key >= Qt.Key_0 && event.key <= Qt.Key_9)
            key = String.fromCharCode(event.key)
          else if (event.key >= Qt.Key_F1 && event.key <= Qt.Key_F12)
            key = "F" + (event.key - Qt.Key_F1 + 1)
          else {
            var names = {}
            names[Qt.Key_Space] = "SPACE"
            names[Qt.Key_Slash] = "SLASH"
            names[Qt.Key_Question] = "SLASH"
            names[Qt.Key_Return] = "RETURN"
            names[Qt.Key_Enter] = "RETURN"
            names[Qt.Key_Tab] = "TAB"
            names[Qt.Key_Backtab] = "TAB"
            names[Qt.Key_Escape] = "ESCAPE"
            names[Qt.Key_Home] = "HOME"
            names[Qt.Key_End] = "END"
            names[Qt.Key_Insert] = "INSERT"
            names[Qt.Key_Delete] = "DELETE"
            names[Qt.Key_PageUp] = "PAGEUP"
            names[Qt.Key_PageDown] = "PAGEDOWN"
            names[Qt.Key_Up] = "UP"
            names[Qt.Key_Down] = "DOWN"
            names[Qt.Key_Left] = "LEFT"
            names[Qt.Key_Right] = "RIGHT"
            names[Qt.Key_Period] = "PERIOD"
            names[Qt.Key_Comma] = "COMMA"
            names[Qt.Key_Minus] = "MINUS"
            names[Qt.Key_Equal] = "EQUAL"
            names[Qt.Key_BracketLeft] = "BRACKETLEFT"
            names[Qt.Key_BracketRight] = "BRACKETRIGHT"
            names[Qt.Key_Semicolon] = "SEMICOLON"
            names[Qt.Key_Apostrophe] = "APOSTROPHE"
            names[Qt.Key_QuoteLeft] = "GRAVE"
            names[Qt.Key_Backslash] = "BACKSLASH"
            // Shifted symbols belong to their base physical key + SHIFT.
            var shiftedNames = {}
            shiftedNames[Qt.Key_Exclam] = "1"
            shiftedNames[Qt.Key_At] = "2"
            shiftedNames[Qt.Key_NumberSign] = "3"
            shiftedNames[Qt.Key_Dollar] = "4"
            shiftedNames[Qt.Key_Percent] = "5"
            shiftedNames[Qt.Key_AsciiCircum] = "6"
            shiftedNames[Qt.Key_Ampersand] = "7"
            shiftedNames[Qt.Key_Asterisk] = "8"
            shiftedNames[Qt.Key_ParenLeft] = "9"
            shiftedNames[Qt.Key_ParenRight] = "0"
            shiftedNames[Qt.Key_Underscore] = "MINUS"
            shiftedNames[Qt.Key_Plus] = "EQUAL"
            shiftedNames[Qt.Key_BraceLeft] = "BRACKETLEFT"
            shiftedNames[Qt.Key_BraceRight] = "BRACKETRIGHT"
            shiftedNames[Qt.Key_Bar] = "BACKSLASH"
            shiftedNames[Qt.Key_Colon] = "SEMICOLON"
            shiftedNames[Qt.Key_Quotedbl] = "APOSTROPHE"
            shiftedNames[Qt.Key_Less] = "COMMA"
            shiftedNames[Qt.Key_Greater] = "PERIOD"
            shiftedNames[Qt.Key_AsciiTilde] = "GRAVE"
            shiftedNames[Qt.Key_Question] = "SLASH"
            if (shiftedNames[event.key] !== undefined) {
              key = shiftedNames[event.key]
              shiftedSymbol = true
            } else {
              key = names[event.key] || ""
            }
          }
          if (!key) return
          var parts = []
          if (event.modifiers & Qt.MetaModifier) parts.push("SUPER")
          if (event.modifiers & Qt.ControlModifier) parts.push("CTRL")
          if (event.modifiers & Qt.AltModifier) parts.push("ALT")
          if ((event.modifiers & Qt.ShiftModifier) || shiftedSymbol) parts.push("SHIFT")
          if (!parts.length || (event.modifiers & (Qt.KeypadModifier | Qt.GroupSwitchModifier))) return
          captureBox.heldKey = event.key
          dialog.capturedShortcut = parts.concat([key]).join(" + ")
          dialog.actionRequested("save", dialog.capturedShortcut)
        }
        Keys.onReleased: function(event) {
          if (event.key === captureBox.heldKey) captureBox.heldKey = 0
          event.accepted = true
        }
        onActiveFocusChanged: if (!activeFocus) heldKey = 0
        Label {
          anchors.centerIn: parent
          text: dialog.capturedShortcut
            || (dialog.savedShortcut !== "" ? dialog.savedShortcut
              : captureBox.activeFocus ? "No shortcut assigned — press a new one…"
                : "Click to record a shortcut")
          color: dialog.foreground
          font.family: dialog.fontFamily
          font.pixelSize: Style.font.bodySmall
        }
        MouseArea { anchors.fill: parent; onClicked: captureBox.forceActiveFocus() }
      }
      Label {
        text: dialog.running ? "Checking and saving…"
          : captureBox.activeFocus && !shortcutInhibitor.active
            ? "Press Escape or click Done to cancel."
            : ""
        textFormat: Text.PlainText
        visible: dialog.running || (captureBox.activeFocus && !shortcutInhibitor.active)
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        color: dialog.foreground
        font.family: dialog.fontFamily
        font.pixelSize: Style.font.caption
      }
      RowLayout {
        spacing: Style.space(8)
        Label {
          visible: dialog.result !== ""
          text: dialog.result
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignLeft
          wrapMode: Text.WordWrap
          color: /\bremoved\b/.test(dialog.result) ? Commons.Color.accent
            : /saved|Available|No shortcut/.test(dialog.result) ? Commons.Color.accent
            : Commons.Color.urgent
          font.family: dialog.fontFamily
          font.pixelSize: Style.font.caption
        }
        Button {
          focusable: true
          Accessible.role: Accessible.Button
          Accessible.name: text !== "" ? text : tooltipText
          objectName: "replaceShortcutButton"
          bordered: true
          borderSpec: Border.controlSpec("normal", foreground, accent)
          visible: dialog.pendingShortcut !== ""
          text: "Replace"
          enabled: !dialog.running
          foreground: Commons.Color.urgent
          fontFamily: dialog.fontFamily
          fontSize: Style.font.caption
          onClicked: dialog.actionRequested("replace", dialog.pendingShortcut)
        }
        Button {
          focusable: true
          Accessible.role: Accessible.Button
          Accessible.name: text !== "" ? text : tooltipText
          bordered: true
          borderSpec: Border.controlSpec("normal", foreground, accent)
          text: "Test"
          enabled: !dialog.running && dialog.savedShortcut !== ""
          foreground: dialog.foreground
          fontFamily: dialog.fontFamily
          fontSize: Style.font.caption
          onClicked: dialog.actionRequested("test", "")
        }
        Button {
          focusable: true
          Accessible.role: Accessible.Button
          Accessible.name: text !== "" ? text : tooltipText
          bordered: true
          borderSpec: Border.controlSpec("normal", foreground, accent)
          text: "Remove shortcut"
          enabled: !dialog.running && dialog.savedShortcut !== ""
          foreground: dialog.foreground
          fontFamily: dialog.fontFamily
          fontSize: Style.font.caption
          onClicked: dialog.actionRequested("remove", "")
        }
        Button {
          focusable: true
          Accessible.role: Accessible.Button
          Accessible.name: text !== "" ? text : tooltipText
          bordered: true
          borderSpec: Border.controlSpec("normal", foreground, accent)
          text: "Done"
          enabled: !dialog.running
          foreground: dialog.foreground
          fontFamily: dialog.fontFamily
          fontSize: Style.font.caption
          onClicked: dialog.closeRequested()
        }
      }
    }
  }
}
