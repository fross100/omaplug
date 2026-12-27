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
  required property var updateStates
  required property var marketplaceMap
  required property var localCommits
  required property var incomingCommits
  required property var updateDetails
  required property var localDirty
  required property var localStatusOk
  required property bool marketplaceFetching
  required property bool marketplaceFetchFailed
  required property bool checking
  required property bool updateRunning
  required property bool updatingAll
  required property int pendingCount
  required property int bulkCount
  required property string bulkLabel
  required property bool bulkReady
  required property string summary

  required property var iconFor
  required property var iconFileFor
  required property var whatsNewUrlFor

  signal closeRequested
  signal tabRequested(int direction)
  signal openUrlRequested(string url)
  signal updatePluginRequested(string sourceKey)
  signal updateAllRequested

  visible: open

  // Preserve scroll and delegate state after the page has been opened once.
  property bool _stayLoaded: false
  onOpenChanged: {
    if (open) {
      _stayLoaded = true
      Qt.callLater(page.focusPage)
    }
  }

  function focusPage() {
    if (page.open && updatesLoader.item && updatesLoader.item.focusPage)
      updatesLoader.item.focusPage()
  }

  function updateDetailText(key) {
    var detail = String((typeof updateDetails !== "undefined" && updateDetails
      ? updateDetails[String(key)] : "") || "")
    var labels = {
      "fetch-failed": "could not reach the repository",
      "inspect-failed": "could not inspect local changes",
      "invalid-fetch-head": "invalid remote response",
      "no-result": "no result reported",
      "modified": "local changes",
      "detached": "detached HEAD",
      "ahead": "local commits ahead",
      "diverged": "local commits diverged",
      "symlink": "symlinked plugin",
      "not-git-managed": "not a git checkout",
      "no-origin": "no git remote",
      "no-commits": "no commits"
    }
    return labels[detail] || detail.replace(/-/g, " ")
  }

  function detailSuffix(key) {
    var detail = updateDetailText(key)
    return detail !== "" ? " (" + detail + ")" : ""
  }

  function statusText(key) {
    var state = updateStates[key]
    if (!state) return "Pending"
    if (state === "CHECK") return "Checking…"
    if (state === "CURRENT") return "Up to date"
    if (state === "UPDATE") return "Update available"
    if (state === "LOCAL_CHANGES") return "Local changes" + detailSuffix(key)
    if (state === "LOCAL") return "Local plugin" + detailSuffix(key)
    if (state === "ERROR") return "Error" + detailSuffix(key)
    return state
  }

  function statusColor(key) {
    var state = updateStates[key]
    if (state === "UPDATE") return Style.selectedStateColor(foreground, Commons.Color.accent)
    if (state === "ERROR") return Commons.Color.urgent
    if (state === "CURRENT") return Qt.darker(foreground, 1.6)
    if (state === "LOCAL_CHANGES" || state === "LOCAL") return Qt.darker(foreground, 1.5)
    return Qt.darker(foreground, 1.4)
  }

  function verificationText(id, sourceKey) {
    if (marketplaceFetching) return "Checking verification…"
    if (marketplaceFetchFailed) return "Verification unavailable"
    var entry = marketplaceMap[String(id)]
    if (updateStates[String(sourceKey)] === "UPDATE")
      return Presentation.commitVerification(entry, incomingCommits[String(sourceKey)])
    if (entry) {
      var local = String((localCommits || {})[String(sourceKey)] || "")
      var snapshot = String(entry.snapshotCommit || "")
      var dirty = typeof localDirty !== "undefined" && !!localDirty
        && localDirty[String(sourceKey)] === true
      var statusOk = typeof localStatusOk !== "undefined" && !!localStatusOk
        && localStatusOk[String(sourceKey)] === true
      var state = updateStates[String(sourceKey)]
      var inspectFailed = state === "ERROR"
        && String((typeof updateDetails !== "undefined" && updateDetails
          ? updateDetails[String(sourceKey)] : "") || "") === "inspect-failed"
      if (entry.verified === true && snapshot !== "" && local !== "" && snapshot === local) {
        if (state === "LOCAL_CHANGES" || dirty) return "Modified"
        if (!statusOk || inspectFailed) return "Unverified"
        return "Verified"
      }
      if (entry.verified === true && snapshot !== "" && local !== "" && snapshot !== local) return "Update Unverified"
      if (entry.snapshotStatus === "update-unverified") return "Update Unverified"
      return "Unverified"
    }
    if (marketplaceFetching) return "Checking verification…"
    if (marketplaceFetchFailed) return "Verification unavailable"
    return "Not listed"
  }

  function verificationColor(id, sourceKey) {
    var entry = marketplaceMap[String(id)]
    var status = verificationText(id, sourceKey)
    if (status === "Verified") return Commons.Color.accent
    if (status === "Update Unverified" || status === "Modified")
      return Qt.hsla(0.12, 0.75, 0.55, 1)
    return Qt.darker(foreground, 2.0)
  }

  // Swallows clicks that land in a gap between controls (margins, spacing,
  // below a short list) so they don't fall through to whatever is rendered
  // behind this page - the main plugin list is still visible/enabled there.
  // Declared before the Loader so its buttons/rows still take priority for
  // clicks that actually land on them; same pattern as the dialogs'
  // full-page MouseArea (panel/dialogs/Confirm.qml, Review.qml).
  MouseArea {
    anchors.fill: parent
    onClicked: {}
  }

  Loader {
    id: updatesLoader
    anchors.fill: parent
    active: page.open || page._stayLoaded
    onLoaded: if (page.open) page.focusPage()

    sourceComponent: Component {
      Item {
        function focusPage() {
          updatesKeys.forceActiveFocus()
        }

        PanelKeyCatcher {
          id: updatesKeys
          anchors.fill: parent
          onCloseRequested: page.closeRequested()
          onTabRequested: function(direction) { page.tabRequested(direction) }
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
              text: "Check for updates"
              color: page.foreground
              font.family: page.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
              Layout.fillWidth: true
            }

            Button {
              focusable: true
              Accessible.role: Accessible.Button
              Accessible.name: text !== "" ? text : tooltipText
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

          Rectangle {
            id: checkProgress
            visible: page.checking
            Layout.fillWidth: true
            Layout.preferredHeight: 3
            radius: 1.5
            color: Qt.rgba(page.foreground.r, page.foreground.g, page.foreground.b, 0.15)
            clip: true

            Rectangle {
              id: checkProgressChunk
              width: checkProgress.width * 0.4
              height: checkProgress.height
              radius: checkProgress.radius
              color: Style.selectedStateColor(page.foreground, Commons.Color.accent)

              NumberAnimation on x {
                running: page.checking
                loops: Animation.Infinite
                from: -checkProgressChunk.width
                to: checkProgress.width
                duration: 1100
                easing.type: Easing.InOutQuad
              }
            }
          }

          ListView {
            id: updateList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Style.space(4)
            boundsBehavior: Flickable.StopAtBounds
          boundsMovement: Flickable.StopAtBounds
            model: page.rows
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

            // Same six-rows-per-notch animated step as the main plugin list.
            WheelHandler {
              acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
              onWheel: function(event) {
                var touchpad = event.device && event.device.type === PointerDevice.TouchPad
                var row = updateList.count > 0 ? updateList.contentHeight / updateList.count : Style.space(81)
                var delta = 0
                if (touchpad && event.pixelDelta.y !== 0) {
                  delta = event.pixelDelta.y
                } else if (event.angleDelta.y !== 0) {
                  delta = (event.angleDelta.y / 120) * (row * 1.15)
                } else if (event.pixelDelta.y !== 0) {
                  delta = event.pixelDelta.y * 1.1
                }
                if (delta === 0) return
                updateList.cancelFlick()
                var limit = Math.max(0, updateList.contentHeight - updateList.height)
                var current = updateScroll.running ? updateScroll.targetY : updateList.contentY
                if ((current <= 0 && delta > 0) || (current >= limit && delta < 0)) {
                  event.accepted = true
                  return
                }
                var targetY = Math.max(0, Math.min(limit, current - delta))
                updateScroll.targetY = targetY
                updateScroll.restart()
                event.accepted = true
              }
            }

            SmoothedAnimation {
              id: updateScroll
              target: updateList
              property: "contentY"
              property real targetY: updateList.contentY
              to: targetY
              velocity: -1
              maximumEasingTime: 120
              reversingMode: SmoothedAnimation.Immediate
            }

            delegate: Rectangle {
              id: updateRow

              required property var modelData
              width: updateList.width
              height: Math.max(Style.space(72), row.implicitHeight + Style.space(24))
              radius: Style.cornerRadius > 0 ? Style.cornerRadius : 4
              color: hover.hovered
                ? Style.hoverFillFor(page.foreground, Commons.Color.accent)
                : "transparent"

              RowLayout {
                id: row
                anchors.fill: parent
                anchors.leftMargin: Style.space(10)
                anchors.topMargin: Style.space(8)
                anchors.rightMargin: Style.space(10)
                anchors.bottomMargin: Style.space(12)
                spacing: Style.space(10)

                Rectangle {
                  id: updateIcon
                  Layout.preferredWidth: Style.space(28)
                  Layout.preferredHeight: Layout.preferredWidth
                  radius: 6
                  clip: true
                  color: Presentation.iconColor(updateRow.modelData.name)

                  Plugin.IconGlyph {
                    visible: !updateOwnIcon.visible
                    text: page.iconFor(updateRow.modelData.id) || updateRow.modelData.name.trim().charAt(0).toUpperCase()
                    font.family: page.fontFamily
                    font.pixelSize: Style.font.bodySmall
                  }

                  Plugin.IconImage {
                    id: updateOwnIcon
                    path: page.iconFileFor(updateRow.modelData.id)
                  }
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  Layout.preferredWidth: 0
                  Layout.minimumWidth: 0
                  Layout.maximumHeight: implicitHeight
                  Layout.alignment: Qt.AlignVCenter
                  spacing: Style.space(2)

                  Item {
                    id: updateNameRow
                    Layout.fillWidth: true
                    implicitHeight: Math.max(updateName.implicitHeight, verificationBadge.implicitHeight)

                    Label {
                      id: updateName
                      anchors.verticalCenter: parent.verticalCenter
                      width: Math.min(implicitWidth, Math.max(0, updateNameRow.width - verificationBadge.width - Style.space(8)))
                      text: updateRow.modelData.name
                      textFormat: Text.PlainText
                      color: page.foreground
                      font.family: page.fontFamily
                      font.pixelSize: Style.font.body
                      font.bold: true
                      elide: Label.ElideRight
                    }

                    Rectangle {
                      id: verificationBadge
                      anchors.left: updateName.right
                      anchors.leftMargin: Style.space(8)
                      anchors.verticalCenter: parent.verticalCenter
                      readonly property bool verified: page.verificationText(updateRow.modelData.id, updateRow.modelData.sourceKey) === "Verified"
                      readonly property bool updateUnverified: page.verificationText(updateRow.modelData.id, updateRow.modelData.sourceKey) === "Update Unverified"
                      readonly property bool modified: page.verificationText(updateRow.modelData.id, updateRow.modelData.sourceKey) === "Modified"
                      implicitWidth: verificationLabel.implicitWidth + Style.space(10)
                      implicitHeight: Style.space(16)
                      radius: height / 2
                      color: updateUnverified || modified ? Qt.rgba(0.85, 0.65, 0.13, 0.18)
                        : verified ? Util.alpha(Commons.Color.accent, 0.18) : Util.alpha(page.foreground, 0.08)

                      Label {
                        id: verificationLabel
                        anchors.centerIn: parent
                        text: (verificationBadge.updateUnverified || verificationBadge.modified ? "\uf071 " : verificationBadge.verified ? "\uf058 " : "")
                          + page.verificationText(updateRow.modelData.id, updateRow.modelData.sourceKey)
                        textFormat: Text.PlainText
                        color: page.verificationColor(updateRow.modelData.id, updateRow.modelData.sourceKey)
                        font.family: page.fontFamily
                        font.pixelSize: Style.font.caption - 1
                      }
                    }
                  }

                  Label {
                    text: page.statusText(updateRow.modelData.sourceKey)
                    textFormat: Text.PlainText
                    color: page.statusColor(updateRow.modelData.sourceKey)
                    font.family: page.fontFamily
                    font.pixelSize: Style.font.caption
                    Layout.fillWidth: true
                    elide: Label.ElideRight
                    ToolTip.text: page.updateDetailText(updateRow.modelData.sourceKey)
                    ToolTip.visible: statusDetailHover.hovered && page.updateDetailText(updateRow.modelData.sourceKey) !== ""
                    ToolTip.delay: 400
                    HoverHandler {
                      id: statusDetailHover
                    }
                  }

                  Text {
                    id: whatsNewLink
                    readonly property string url: page.whatsNewUrlFor(updateRow.modelData.sourceKey, updateRow.modelData.id)
                    visible: page.updateStates[String(updateRow.modelData.sourceKey)] === "UPDATE" && url !== ""
                    text: "What's new ↗"
                    textFormat: Text.PlainText
                    color: Commons.Color.accent
                    font.family: page.fontFamily
                    font.pixelSize: Style.font.caption
                    font.underline: whatsNewLinkHover.hovered || activeFocus
                    activeFocusOnTab: whatsNewLink.url !== ""
                    Accessible.role: Accessible.Link
                    Accessible.name: "What's new in " + updateRow.modelData.name
                    Keys.onReturnPressed: page.openUrlRequested(whatsNewLink.url)
                    Keys.onSpacePressed: page.openUrlRequested(whatsNewLink.url)
                    ToolTip.text: url
                    ToolTip.visible: whatsNewLinkHover.hovered
                    ToolTip.delay: 400

                    HoverHandler {
                      id: whatsNewLinkHover
                      cursorShape: Qt.PointingHandCursor
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: page.openUrlRequested(whatsNewLink.url)
                    }
                  }
                }

                Item {
                  id: checkRing
                  visible: page.updateStates[updateRow.modelData.sourceKey] === "CHECK"
                    || page.updateStates[updateRow.modelData.sourceKey] === undefined
                  Layout.alignment: Qt.AlignVCenter
                  Layout.preferredWidth: Style.space(18)
                  Layout.preferredHeight: Style.space(18)

                  Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: "transparent"
                    border.width: 2
                    border.color: Qt.rgba(page.foreground.r, page.foreground.g, page.foreground.b, 0.18)
                  }

                  Item {
                    id: checkRingArc
                    anchors.fill: parent
                    visible: page.updateStates[updateRow.modelData.sourceKey] === "CHECK"
                      || page.updateStates[updateRow.modelData.sourceKey] === undefined

                    RotationAnimation on rotation {
                      running: checkRingArc.visible
                      loops: Animation.Infinite
                      from: 0
                      to: 360
                      duration: 900
                    }

                    Canvas {
                      anchors.fill: parent
                      onPaint: {
                        var context = getContext("2d")
                        context.reset()
                        context.strokeStyle = Style.selectedStateColor(page.foreground, Commons.Color.accent)
                        context.lineWidth = 2
                        context.lineCap = "round"
                        var radius = width / 2 - 2
                        context.beginPath()
                        context.arc(width / 2, height / 2, radius, -Math.PI / 2, Math.PI / 3, false)
                        context.stroke()
                      }
                    }
                  }
                }

                Button {
                  focusable: true
                  Accessible.role: Accessible.Button
                  Accessible.name: text !== "" ? text : tooltipText
                  id: statusButton

                  readonly property string updateState: String(page.updateStates[updateRow.modelData.sourceKey] || "")
                  visible: updateState === "CURRENT" || updateState === "UPDATE" || updateState === "LOCAL_CHANGES"
                    || updateState === "LOCAL" || updateState === "ERROR"
                  text: updateState === "UPDATE" ? "\uEAC2 UPDATE" : "\uF00C"
                  enabled: updateState === "UPDATE" && !page.updateRunning
                  onClicked: page.updatePluginRequested(updateRow.modelData.sourceKey)
                  bordered: true
                  borderSpec: statusButton.hot ? Border.none()
                    : Border.controlSpec("normal", statusButton.foreground, Commons.Color.accent)
                  foreground: updateState === "ERROR" ? Commons.Color.urgent : page.foreground
                  accent: Commons.Color.accent
                  fontFamily: page.fontFamily
                  fontSize: Style.font.caption
                  horizontalPadding: Style.space(8)
                  verticalPadding: Style.space(3)
                  Layout.alignment: Qt.AlignVCenter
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

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            Layout.maximumHeight: implicitHeight

            Label {
              text: page.checking
                ? (page.pendingCount > 0
                    ? "Checking… " + page.pendingCount + " update" + (page.pendingCount > 1 ? "s" : "") + " found"
                    : "Checking…")
                : (page.pendingCount > 0
                    ? page.pendingCount + " update" + (page.pendingCount > 1 ? "s" : "") + " available"
                    : "No updates available")
              color: Qt.darker(page.foreground, 1.5)
              font.family: page.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Label {
              visible: page.summary !== ""
              text: page.summary
              textFormat: Text.PlainText
              color: Style.selectedStateColor(page.foreground, Commons.Color.accent)
              font.family: page.fontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Item {
              Layout.fillWidth: true
            }

            Button {
              focusable: true
              Accessible.role: Accessible.Button
              Accessible.name: text !== "" ? text : tooltipText
              text: page.updatingAll ? "Updating…" : page.bulkLabel
              tooltipText: !page.bulkReady ? "Checking verification…"
                : page.bulkCount === 0 ? "No updates match your selected scope"
                : page.bulkCount + " update(s) match your selected scope"
              enabled: page.bulkCount > 0 && page.bulkReady && !page.checking && !page.updateRunning
              bordered: true
              // Always rendered. A button that disappears whenever there is
              // nothing to do leaves no trace that the feature exists; the
              // enabled binding above already says when it is actionable.
              visible: true
              foreground: page.foreground
              accent: Commons.Color.accent
              fontFamily: page.fontFamily
              fontSize: Style.font.bodySmall
              horizontalPadding: Style.space(12)
              verticalPadding: Style.space(3)
              onClicked: page.updateAllRequested()
            }
          }
        }
      }
    }
  }
}
