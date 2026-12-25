import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root

  moduleName: "io.github.fabean.herdr"
  ipcTarget: "io.github.fabean.herdr"

  readonly property color foreground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.4)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string stateCommand: (Quickshell.env("HOME") || "") + "/.config/omarchy/plugins/io.github.fabean.herdr/state.sh"
  readonly property string focusCommand: (Quickshell.env("HOME") || "") + "/.config/omarchy/plugins/io.github.fabean.herdr/focus-agent.sh"
  readonly property string themeColorsPath: (Quickshell.env("HOME") || "") + "/.local/state/omarchy/current/theme/colors.toml"
  property color runningColor: Commons.Color.accent

  property var state: ({
    online: false,
    total: 0,
    working: 0,
    blocked: 0,
    errors: 0,
    done: 0,
    idle: 0,
    unknown: 0,
    remoteEnabled: false,
    multiSession: false,
    agents: []
  })
  property bool refreshing: false

  readonly property bool online: state && state.online === true
  readonly property int total: Number(state.total || 0)
  readonly property int working: Number(state.working || 0)
  readonly property int blocked: Number(state.blocked || 0)
  readonly property int errors: Number(state.errors || 0)
  readonly property int attentionCount: blocked + errors
  readonly property int activeCount: working + attentionCount
  readonly property var agents: state && Array.isArray(state.agents) ? state.agents : []
  readonly property bool remoteEnabled: state && state.remoteEnabled === true
  readonly property bool sessionsEnabled: state && state.multiSession === true
  readonly property color statusColor: attentionCount > 0 ? urgent : (working > 0 ? runningColor : foreground)
  readonly property string barText: {
    if (!online) return "󰚩 ×"
    if (attentionCount > 0) return "󰚩 " + attentionCount
    if (working > 0) return "󰚩 " + working
    return "󰚩 " + total
  }

  // The bar shows one number, so hovering is where the rest of the picture
  // lives. The counts are ours; the one name that can appear is Herdr's, and
  // the bar renders the bubble as plain text (plugins/bar/Bar.qml tooltipLabel).
  readonly property string tooltipText: {
    if (!online) return "Herdr is not running"
    var parts = []
    if (attentionCount > 0) {
      var blocking = firstAttentionLabel()
      parts.push(attentionCount + " attention" + (blocking !== "" ? " (" + blocking + ")" : ""))
    }
    if (working > 0) parts.push(working + " working")
    var doneCount = Number(state.done || 0)
    if (doneCount > 0) parts.push(doneCount + " done")
    var idleCount = Number(state.idle || 0)
    if (idleCount > 0) parts.push(idleCount + " idle")
    var unknownCount = Number(state.unknown || 0)
    if (unknownCount > 0) parts.push(unknownCount + " unknown")
    return parts.length > 0 ? parts.join(" · ") : "No agents"
  }

  visible: true
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function parseState(raw) {
    try {
      var parsed = JSON.parse(String(raw || ""))
      if (parsed && typeof parsed === "object") state = parsed
    } catch (e) {
      console.warn("io.github.fabean.herdr: invalid state output", e)
    }
  }

  function refresh() {
    if (stateProcess.running) return
    refreshing = true
    stateProcess.running = true
  }

  function focusAgent(agent) {
    if (!agent || focusProcess.running) return
    focusProcess.command = [root.focusCommand, String(agent.host || ""),
      String(agent.session || "default"), String(agent.terminalId || agent.paneId || ""),
      String(agent.backend || "herdr")]
    focusProcess.running = true
    close()
  }

  function loadRunningColor(raw) {
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var match = lines[i].match(/^\s*green\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
      if (match) {
        runningColor = match[1]
        return
      }
    }
    runningColor = Commons.Color.accent
  }

  function agentColor(status, fallback) {
    if (status === "blocked" || status === "error") return urgent
    if (status === "working") return runningColor
    return fallback
  }

  function statusGlyph(status) {
    if (status === "working") return "󰐊"
    if (status === "blocked") return ""
    if (status === "error") return ""
    if (status === "done") return ""
    if (status === "idle") return "󰒲"
    return "?"
  }

  function statusLabel(status) {
    var text = String(status || "unknown")
    return text.charAt(0).toUpperCase() + text.slice(1)
  }

  // Where an agent comes from: the machine while Herdr aggregates several, the
  // session while more than one named session is running. A lone local session
  // needs neither, so the name stays as bare as it was.
  function agentLabel(agent) {
    if (!agent || typeof agent !== "object") return ""
    var parts = []
    if (remoteEnabled) parts.push(String(agent.host || "") || "local")
    if (sessionsEnabled) parts.push(String(agent.session || "default"))
    var name = String(agent.name || "Agent")
    return parts.length > 0 ? parts.join("/") + ": " + name : name
  }

  // The agent that wants a human first. The list is already sorted with
  // blocked agents ahead of everything else.
  function firstAttentionLabel() {
    for (var i = 0; i < agents.length; i++) {
      var status = String(agents[i].status || "")
      if (status !== "blocked" && status !== "error") continue
      var label = agentLabel(agents[i]).replace(/\s+/g, " ")
      return label.length > 40 ? label.slice(0, 39) + "…" : label
    }
    return ""
  }

  // The row's second line: which program is in the pane, where the pane is, and
  // the directory it works in. Herdr names the same agent in several parts, so
  // the pieces are laid out as they arrive rather than in a fixed order.
  function agentDetail(agent) {
    if (!agent || typeof agent !== "object") return ""
    var parts = []
    var program = String(agent.agent || "")
    if (program !== "") parts.push(program)
    var place = String(agent.terminalId || agent.paneId || "")
    if (place !== "") parts.push(place)
    var cwd = String(agent.cwd || "")
    if (cwd !== "") parts.push(cwd)
    return parts.join(" · ")
  }

  function heroDetail() {
    if (!online) return "Offline"
    if (activeCount > 0) return activeCount + " active"
    return total + " agents"
  }

  onOpenedChanged: if (opened) {
    refresh()
    if (agentFlick) agentFlick.contentY = 0
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  Process {
    id: stateProcess
    command: [root.stateCommand]
    running: false

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseState(text)
    }

    onExited: function(exitCode) {
      root.refreshing = false
      if (exitCode !== 0) console.warn("io.github.fabean.herdr: state command exited", exitCode)
    }
  }

  Process { id: focusProcess }

  FileView {
    path: root.themeColorsPath
    watchChanges: true
    printErrors: false
    onLoaded: root.loadRunningColor(text())
    onFileChanged: reload()
    onLoadFailed: root.runningColor = Color.accent
  }

  Timer {
    interval: 3000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barText
    active: root.activeCount > 0
    activeColor: root.statusColor
    fontSize: Style.font.bodySmall
    horizontalMargin: 3.5
    tooltipText: root.tooltipText

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) root.refresh()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(contentColumn.implicitHeight, Style.space(620))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (dy !== 0) {
          agentFlick.contentY = Math.max(0, Math.min(
            agentFlick.contentY + dy * Style.space(58),
            Math.max(0, agentFlick.contentHeight - agentFlick.height)
          ))
        }
      }
      onActivateRequested: root.refresh()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text) { if (text === "r" || text === "R") root.refresh() }

      Flickable {
        id: agentFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: contentColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: contentColumn
          width: agentFlick.width
          spacing: Style.space(12)

          PanelHero {
            width: parent.width
            title: "Herdr"
            meta: root.online ? (root.activeCount > 0 ? "AGENTS IN MOTION" : "HERD AT REST") : "NOT RUNNING"
            detail: root.heroDetail()
            foreground: root.foreground
            fontFamily: root.fontFamily

            iconComponent: Component {
              Text {
                text: "󰚩"
                textFormat: Text.PlainText
                color: root.statusColor
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
          }

          Text {
            visible: !root.online
            width: parent.width
            text: "Herdr is not running"
            textFormat: Text.PlainText
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            horizontalAlignment: Text.AlignHCenter
            topPadding: Style.space(24)
            bottomPadding: Style.space(24)
          }

          PanelSeparator {
            visible: root.online
            foreground: root.foreground
          }

          Column {
            visible: root.online
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              text: "OVERVIEW"
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              SummaryCell { label: "Working"; value: root.working; active: root.working > 0; runningCell: true }
              SummaryCell { label: "Attention"; value: root.attentionCount; active: root.attentionCount > 0; urgentCell: true }
              SummaryCell { label: "Done"; value: Number(root.state.done || 0) }
              SummaryCell { label: "Idle"; value: Number(root.state.idle || 0) }
            }
          }

          PanelSeparator {
            visible: root.online && root.agents.length > 0
            foreground: root.foreground
          }

          Column {
            visible: root.online && root.agents.length > 0
            width: parent.width
            spacing: Style.space(8)

            PanelSectionHeader {
              width: parent.width
              text: "AGENTS  ·  " + root.total
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: root.agents

              AgentRow {
                width: parent ? parent.width : 0
                agent: modelData
                rowIndex: index
              }
            }
          }
        }
      }
    }
  }

  component SummaryCell: Rectangle {
    id: summaryCell
    property string label: ""
    property int value: 0
    property bool active: false
    property bool urgentCell: false
    property bool runningCell: false

    width: (parent.width - parent.spacing * 3) / 4
    implicitHeight: summaryLabels.implicitHeight + Style.space(12)
    radius: Style.cornerRadius
    color: summaryCell.active
      ? Style.selectedFillFor(summaryCell.urgentCell ? root.urgent : root.foreground, Color.accent)
      : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.035)

    Column {
      id: summaryLabels
      anchors.centerIn: parent
      spacing: Style.space(2)

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: summaryCell.value
        textFormat: Text.PlainText
        color: summaryCell.active
          ? (summaryCell.urgentCell ? root.urgent : (summaryCell.runningCell ? root.runningColor : root.foreground))
          : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: summaryCell.label.toUpperCase()
        textFormat: Text.PlainText
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }
    }
  }

  component AgentRow: Column {
    id: agentRow
    property var agent: ({})
    property int rowIndex: 0

    spacing: Style.space(8)

    PanelSeparator {
      visible: agentRow.rowIndex > 0
      foreground: root.foreground
      strength: 0.07
    }

    Item {
      width: agentRow.width
      implicitHeight: Math.max(agentGlyph.implicitHeight, agentLabels.implicitHeight, agentStatus.implicitHeight)
      height: implicitHeight

      MouseArea {
        anchors.fill: parent
        z: 1
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.focusAgent(agentRow.agent)
      }

      Text {
        id: agentGlyph
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        text: root.statusGlyph(String(agentRow.agent.status || "unknown"))
        textFormat: Text.PlainText
        color: root.agentColor(String(agentRow.agent.status || "unknown"), root.foreground)
        font.family: root.fontFamily
        font.pixelSize: Style.font.subtitle
      }

      Column {
        id: agentLabels
        anchors.left: agentGlyph.right
        anchors.leftMargin: Style.space(10)
        anchors.right: agentStatus.left
        anchors.rightMargin: Style.space(12)
        spacing: Style.space(2)

        Text {
          width: parent.width
          text: root.agentLabel(agentRow.agent)
          textFormat: Text.PlainText
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.bold: agentRow.agent.status === "working" || agentRow.agent.status === "blocked" || agentRow.agent.status === "error"
          elide: Text.ElideRight
        }

        Text {
          width: parent.width
          text: root.agentDetail(agentRow.agent)
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideMiddle
        }
      }

      Text {
        id: agentStatus
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: root.statusLabel(String(agentRow.agent.status || "unknown"))
        textFormat: Text.PlainText
        color: root.agentColor(String(agentRow.agent.status || "unknown"), root.dim)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: agentRow.agent.status === "blocked" || agentRow.agent.status === "error"
      }
    }
  }
}
