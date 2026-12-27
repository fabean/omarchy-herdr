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

  // The bar draws this widget once per monitor, and each copy would otherwise
  // run its own poll: two screens meant two `herdr` calls, and two SSH rounds
  // per remote host, every three seconds. The first live instance polls and the
  // rest render what it produced.
  readonly property var instances: bar && typeof bar.moduleWidgets === "function" ? bar.moduleWidgets(moduleName) : []
  readonly property var source: instances.length > 0 ? instances[0] : root
  readonly property var view: source && source !== root ? source.state : state

  readonly property bool online: view && view.online === true
  readonly property int total: Number(view.total || 0)
  readonly property int working: Number(view.working || 0)
  readonly property int blocked: Number(view.blocked || 0)
  readonly property int errors: Number(view.errors || 0)
  readonly property int attentionCount: blocked + errors
  readonly property int activeCount: working + attentionCount
  readonly property var agents: view && Array.isArray(view.agents) ? view.agents : []
  readonly property bool remoteEnabled: view && view.remoteEnabled === true
  readonly property bool sessionsEnabled: view && view.multiSession === true
  readonly property color statusColor: attentionCount > 0 ? urgent : (working > 0 ? runningColor : foreground)
  readonly property string barText: {
    if (!online) return "󰚩 ×"
    if (attentionCount > 0) return "󰚩 " + Commons.I18n.formatNumber(attentionCount)
    if (working > 0) return "󰚩 " + Commons.I18n.formatNumber(working)
    return "󰚩 " + Commons.I18n.formatNumber(total)
  }

  // The bar shows one number, so hovering is where the rest of the picture
  // lives. The counts are ours; the one name that can appear is Herdr's, and
  // the bar renders the bubble as plain text (plugins/bar/Bar.qml tooltipLabel).
  readonly property string tooltipText: {
    if (!online) return strings.t("tooltip.offline")
    var parts = []
    if (attentionCount > 0) {
      var blocking = firstAttentionLabel()
      var wanting = Commons.I18n.formatNumber(attentionCount)
      parts.push(blocking !== ""
        ? strings.t("tooltip.attentionNamed").arg(wanting).arg(blocking)
        : strings.t("tooltip.attention").arg(wanting))
    }
    if (working > 0) parts.push(strings.t("tooltip.working").arg(Commons.I18n.formatNumber(working)))
    var doneCount = Number(view.done || 0)
    if (doneCount > 0) parts.push(strings.t("tooltip.done").arg(Commons.I18n.formatNumber(doneCount)))
    var idleCount = Number(view.idle || 0)
    if (idleCount > 0) parts.push(strings.t("tooltip.idle").arg(Commons.I18n.formatNumber(idleCount)))
    var unknownCount = Number(view.unknown || 0)
    if (unknownCount > 0) parts.push(strings.t("tooltip.unknown").arg(Commons.I18n.formatNumber(unknownCount)))
    return parts.length > 0 ? parts.join(" · ") : strings.t("tooltip.none")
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
    if (source && source !== root) {
      source.refresh()
      return
    }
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

  // A status Herdr has no catalog entry for still reads as a word rather than a
  // key, which is also what a language that has not translated it yet shows.
  function statusLabel(status) {
    var name = String(status || "unknown")
    var fallback = name.charAt(0).toUpperCase() + name.slice(1)
    return strings.t("status." + name, fallback)
  }

  // Where an agent comes from: the machine while Herdr aggregates several, the
  // session while more than one named session is running. A lone local session
  // needs neither, so the name stays as bare as it was.
  function agentLabel(agent) {
    if (!agent || typeof agent !== "object") return ""
    var parts = []
    if (remoteEnabled) parts.push(String(agent.host || "") || "local")
    if (sessionsEnabled) parts.push(String(agent.session || "default"))
    var name = String(agent.name || strings.t("agent.fallback"))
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
    if (!online) return strings.t("hero.detail.offline")
    if (activeCount > 0) return strings.t("hero.detail.active").arg(Commons.I18n.formatNumber(activeCount))
    return strings.tn("hero.detail.agents", total).arg(Commons.I18n.formatNumber(total))
  }

  // ---- the list: filter, group, selection -------------------------------
  // docs/agent-list.md is the spec these functions implement.

  property string filterText: ""
  property int groupMode: 0
  property string selectedKey: ""
  property var agentsByKey: ({})
  property var sectionCounts: ({})
  property string modelSignature: ""

  readonly property var groupModes: ["attention", "repo", "workspace", "program", "session"]
  readonly property string groupModeName: groupModes[groupMode]
  readonly property string locale: Commons.I18n.formatLocale
  readonly property int rowHeight: Style.space(46)
  readonly property int listHeight: Math.min(Math.max(rowModel.count, 1) * rowHeight, Style.space(340))
  readonly property string emptyStateText: {
    if (agents.length === 0) return strings.t("list.empty.herd")
    return strings.t("list.empty.filter").arg(filterText)
  }

  // Lowercase in the shell's locale and drop combining marks, so a title with
  // an accent can be found without typing it.
  function fold(text) {
    var folded = String(text || "").toLocaleLowerCase(locale)
    if (folded.normalize) folded = folded.normalize("NFD").replace(/[\u0300-\u036f]/g, "")
    return folded
  }

  function matches(agent, tokens) {
    if (tokens.length === 0) return true
    var hay = fold([agent.name, agent.agent, agent.repo, agent.cwd, agent.session,
                    agent.host, agent.workspace, agent.tab].join(" "))
    for (var i = 0; i < tokens.length; i++)
      if (hay.indexOf(tokens[i]) < 0) return false
    return true
  }

  function placeLabel(agent) {
    var parts = []
    if (agent.host) parts.push(String(agent.host))
    if (agent.session) parts.push(String(agent.session))
    return parts.length > 0 ? parts.join("/") : strings.t("list.group.none")
  }

  function attentionSection(status) {
    if (status === "blocked" || status === "error") return strings.t("list.group.attention")
    if (status === "working") return strings.t("list.group.working")
    if (status === "done") return strings.t("list.group.done")
    if (status === "idle") return strings.t("list.group.idle")
    return strings.t("list.group.other")
  }

  function sectionOf(agent) {
    switch (groupModeName) {
      case "repo": return String(agent.repo || "") || strings.t("list.group.none")
      case "workspace": return String(agent.workspace || "") || placeLabel(agent)
      case "program": return String(agent.agent || "") || strings.t("list.group.none")
      case "session": return placeLabel(agent)
      default: return attentionSection(String(agent.status || "unknown"))
    }
  }

  // Rows carry only identity and section; everything that changes between polls
  // is read through agentsByKey, so a poll that changes only statuses creates no
  // delegates.
  function rebuildModel() {
    var tokens = fold(filterText).split(/\s+/).filter(function(token) { return token.length > 0 })
    var rows = []
    var lookup = ({})
    var counts = ({})
    for (var i = 0; i < agents.length; i++) {
      var agent = agents[i] || ({})
      if (!matches(agent, tokens)) continue
      var key = String(agent.key || "")
      var section = sectionOf(agent)
      rows.push({ key: key, group: section })
      lookup[key] = agent
      counts[section] = (counts[section] || 0) + 1
    }
    agentsByKey = lookup
    sectionCounts = counts

    var signature = rows.map(function(row) { return row.group + "\u0001" + row.key }).join("\u0002")
    if (signature === modelSignature) return
    modelSignature = signature
    rowModel.clear()
    if (rows.length > 0) rowModel.append(rows)
  }

  function visibleKeys() {
    var keys = []
    for (var i = 0; i < rowModel.count; i++) keys.push(String(rowModel.get(i).key))
    return keys
  }

  // Selection is a key. If it survived the rebuild it stays; otherwise the row
  // now sitting at the old index takes over, clamped to the list.
  function restoreSelection(preferredIndex) {
    var keys = visibleKeys()
    if (keys.length === 0) {
      selectedKey = ""
      agentList.currentIndex = -1
      return
    }
    var index = keys.indexOf(selectedKey)
    if (index < 0) {
      var at = Math.max(0, Math.min(preferredIndex || 0, keys.length - 1))
      selectedKey = keys[at]
      index = at
    }
    if (agentList.currentIndex !== index) agentList.currentIndex = index
  }

  function revealSelection() {
    var index = visibleKeys().indexOf(selectedKey)
    if (index >= 0) agentList.positionViewAtIndex(index, ListView.Contain)
  }

  function moveSelection(delta) {
    var keys = visibleKeys()
    if (keys.length === 0) return
    var index = keys.indexOf(selectedKey)
    if (index < 0) index = delta > 0 ? -1 : 0
    var next = Math.max(0, Math.min(index + delta, keys.length - 1))
    selectedKey = keys[next]
    agentList.currentIndex = next
    agentList.positionViewAtIndex(next, ListView.Contain)
  }

  function setFilter(text) {
    var next = String(text || "")
    if (next === filterText) return
    var previous = visibleKeys().indexOf(selectedKey)
    filterText = next
    if (filterInput.text !== next) filterInput.text = next
    rebuildModel()
    restoreSelection(previous < 0 ? 0 : previous)
    revealSelection()
  }

  function cycleGroup() {
    groupMode = (groupMode + 1) % groupModes.length
    rebuildModel()
    restoreSelection(0)
    revealSelection()
  }

  function activateSelection() {
    var agent = agentsByKey[selectedKey]
    if (agent) {
      focusAgent(agent)
      return
    }
    var keys = visibleKeys()
    if (keys.length > 0) {
      selectedKey = keys[0]
      agentList.currentIndex = 0
      focusAgent(agentsByKey[selectedKey])
      return
    }
    refresh()
  }

  // FilterInput forwards every key here first; whatever is not handled is typed
  // into the search line.
  function handleKey(event) {
    if (event.key === Qt.Key_Escape) {
      if (filterText !== "") setFilter("")
      else close()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
      moveSelection(event.key === Qt.Key_Down ? 1 : -1)
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
      activateSelection()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      switchPanel(event.key === Qt.Key_Backtab ? -1 : 1)
      event.accepted = true
      return
    }
    if (event.modifiers & Qt.ControlModifier) {
      if (event.key === Qt.Key_G) { cycleGroup(); event.accepted = true; return }
      if (event.key === Qt.Key_R) { refresh(); event.accepted = true; return }
    }
    if (Util.editsFilter(event, filterText)) {
      setFilter(Util.editedFilter(event, filterText))
      event.accepted = true
    }
  }

  onAgentsChanged: rebuildModel()

  onOpenedChanged: if (opened) {
    refresh()
    rebuildModel()
    restoreSelection(0)
    Qt.callLater(function() {
      filterInput.forceActiveFocus()
      revealSelection()
    })
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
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
    onLoadFailed: root.runningColor = Commons.Color.accent
  }

  Timer {
    interval: 3000
    running: root.source === root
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
    focusTarget: filterInput
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(contentColumn.implicitHeight, Style.space(620))

    Item {
      id: keyHandler
      anchors.fill: parent
      Keys.onPressed: function(event) { root.handleKey(event) }

      Column {
        id: contentColumn
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(12)

        PanelHero {
          width: parent.width
          title: "Herdr"
          meta: root.online ? (root.activeCount > 0 ? strings.t("hero.meta.moving") : strings.t("hero.meta.rest")) : strings.t("hero.meta.offline")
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
          text: strings.t("panel.offline")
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
            text: strings.t("panel.overview")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Row {
            width: parent.width
            spacing: Style.space(8)

            SummaryCell { label: strings.t("summary.working"); value: root.working; active: root.working > 0; runningCell: true }
            SummaryCell { label: strings.t("summary.attention"); value: root.attentionCount; active: root.attentionCount > 0; urgentCell: true }
            SummaryCell { label: strings.t("summary.done"); value: Number(root.view.done || 0) }
            SummaryCell { label: strings.t("summary.idle"); value: Number(root.view.idle || 0) }
          }
        }

        PanelSeparator {
          visible: root.online
          foreground: root.foreground
        }

        Row {
          visible: root.online
          width: parent.width
          height: Style.space(30)
          spacing: Style.space(8)

          Item {
            id: searchBox
            width: parent.width - groupChip.width - parent.spacing
            height: parent.height

            FilterInput {
              id: filterInput
              anchors.fill: parent
              keyHandler: keyHandler
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              onTextChanged: root.setFilter(text)
            }

            Text {
              anchors.fill: parent
              verticalAlignment: Text.AlignVCenter
              visible: !root.filterText && !filterInput.preeditText
              text: strings.t("list.search")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              elide: Text.ElideRight
            }
          }

          Rectangle {
            id: groupChip
            width: groupChipLabel.implicitWidth + Style.space(14)
            height: parent.height
            radius: Style.cornerRadius
            color: groupChipMouse.containsMouse
              ? Style.selectedFillFor(root.foreground, root.runningColor)
              : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)

            Text {
              id: groupChipLabel
              anchors.centerIn: parent
              text: strings.t("list.groupButton").arg(strings.t("list.mode." + root.groupModeName))
              textFormat: Text.PlainText
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            MouseArea {
              id: groupChipMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.cycleGroup()
            }
          }
        }

        PanelSectionHeader {
          visible: root.online
          width: parent.width
          text: strings.t("panel.agents").arg(Commons.I18n.formatNumber(rowModel.count))
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        ListView {
          id: agentList
          visible: root.online && rowModel.count > 0
          width: parent.width
          height: root.listHeight
          clip: true
          model: rowModel
          spacing: Style.space(2)
          boundsBehavior: Flickable.StopAtBounds
          currentIndex: -1

          section.property: "group"
          section.criteria: ViewSection.FullString
          section.delegate: Component {
            Item {
              required property string group
              width: ListView.view ? ListView.view.width : 0
              height: Style.space(26)

              Text {
                anchors.left: parent.left
                anchors.leftMargin: Style.space(4)
                anchors.right: sectionCount.left
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                text: group
                textFormat: Text.PlainText
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                elide: Text.ElideRight
              }

              Text {
                id: sectionCount
                anchors.right: parent.right
                anchors.rightMargin: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter
                text: Commons.I18n.formatNumber(root.sectionCounts[group] || 0)
                textFormat: Text.PlainText
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }
            }
          }

          delegate: AgentRow {}

          WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            target: null
            onWheel: function(event) { Util.wheelScroll(agentList, event, root.rowHeight * 3) }
          }
        }

        Text {
          visible: root.online && rowModel.count === 0
          width: parent.width
          text: root.emptyStateText
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          topPadding: Style.space(16)
          bottomPadding: Style.space(16)
        }

        Text {
          visible: root.online && rowModel.count > 0
          width: parent.width
          text: strings.t("list.hint")
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          horizontalAlignment: Text.AlignHCenter
          elide: Text.ElideRight
        }
      }
    }
  }

  ListModel { id: rowModel }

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
      ? Style.selectedFillFor(summaryCell.urgentCell ? root.urgent : root.foreground, Commons.Color.accent)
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

  component AgentRow: Rectangle {
    id: agentRow
    required property string key

    readonly property var agent: root.agentsByKey[key] || ({})
    readonly property string status: String(agent.status || "unknown")
    readonly property bool selected: root.selectedKey !== "" && root.selectedKey === key

    width: ListView.view ? ListView.view.width : 0
    height: root.rowHeight
    radius: Style.cornerRadius
    color: selected
      ? Style.selectedFillFor(root.foreground, root.runningColor)
      : (agentRowMouse.containsMouse
          ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.05)
          : "transparent")

    MouseArea {
      id: agentRowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        root.selectedKey = agentRow.key
        root.focusAgent(agentRow.agent)
      }
    }

    Text {
      id: agentGlyph
      anchors.left: parent.left
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: root.statusGlyph(agentRow.status)
      textFormat: Text.PlainText
      color: root.agentColor(agentRow.status, root.foreground)
      font.family: root.fontFamily
      font.pixelSize: Style.font.subtitle
    }

    Column {
      id: agentLabels
      anchors.left: agentGlyph.right
      anchors.leftMargin: Style.space(10)
      anchors.right: agentStatus.left
      anchors.rightMargin: Style.space(12)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)

      Text {
        width: parent.width
        text: (agentRow.agent.focused === true ? "● " : "") + root.agentLabel(agentRow.agent)
        textFormat: Text.PlainText
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.bold: agentRow.status === "working" || agentRow.status === "blocked" || agentRow.status === "error"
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
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: root.statusLabel(agentRow.status)
      textFormat: Text.PlainText
      color: root.agentColor(agentRow.status, root.dim)
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: agentRow.status === "blocked" || agentRow.status === "error"
    }
  }
}
