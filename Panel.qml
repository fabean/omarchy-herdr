import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ListLogic.js" as Logic

Panel {
  id: root

  moduleName: "io.github.fabean.herdr"
  ipcTarget: "io.github.fabean.herdr"

  readonly property color foreground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  // Some themes' muted role is too faint for small metadata. Keep it secondary
  // without sacrificing readability against the popup background.
  readonly property color dim: Util.mix(Commons.Color.muted, foreground, 0.65)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string stateCommand: (Quickshell.env("HOME") || "") + "/.config/omarchy/plugins/io.github.fabean.herdr/state.sh"
  readonly property string focusCommand: (Quickshell.env("HOME") || "") + "/.config/omarchy/plugins/io.github.fabean.herdr/focus-agent.sh"
  readonly property string themeColorsPath: (Quickshell.env("HOME") || "") + "/.local/state/omarchy/current/theme/colors.toml"
  property color runningColor: Commons.Color.accent
  readonly property string layoutMode: Logic.normalizeLayout(setting("layout", "compact"))
  readonly property bool compactLayout: layoutMode === "compact"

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

  function agentLabel(agent) {
    return Logic.agentLabel(agent, remoteEnabled, sessionsEnabled, strings.t("agent.fallback"))
  }

  // The agent the bar's urgent number is about. The list is already sorted with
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

  function heroDetail() {
    if (!online) return strings.t("hero.detail.offline")
    if (activeCount > 0) return strings.t("hero.detail.active").arg(Commons.I18n.formatNumber(activeCount))
    return strings.tn("hero.detail.agents", total).arg(Commons.I18n.formatNumber(total))
  }

  function compactSummary() {
    if (!online) return strings.t("hero.meta.offline")
    var parts = []
    if (working > 0) parts.push(strings.t("tooltip.working").arg(Commons.I18n.formatNumber(working)))
    if (attentionCount > 0) parts.push(strings.t("tooltip.attention").arg(Commons.I18n.formatNumber(attentionCount)))
    var doneCount = Number(view.done || 0)
    if (doneCount > 0) parts.push(strings.t("tooltip.done").arg(Commons.I18n.formatNumber(doneCount)))
    var idleCount = Number(view.idle || 0)
    if (idleCount > 0) parts.push(strings.t("tooltip.idle").arg(Commons.I18n.formatNumber(idleCount)))
    var unknownCount = Number(view.unknown || 0)
    if (unknownCount > 0) parts.push(strings.t("tooltip.unknown").arg(Commons.I18n.formatNumber(unknownCount)))
    return parts.length > 0 ? parts.join(" · ") : strings.t("tooltip.none")
  }

  // Omarchy's inline entry makes the choice live and persistent without a
  // separate settings page. As in the first-party clock, the local assignment
  // gives immediate feedback and updateEntryInline writes the same value back.
  function cycleLayout() {
    var entry = { id: moduleName }
    for (var key in settings) if (key !== "id") entry[key] = settings[key]
    entry.layout = Logic.nextLayout(layoutMode)
    settings = entry
    if (bar && bar.shell && typeof bar.shell.updateEntryInline === "function")
      bar.shell.updateEntryInline(moduleName, entry)
  }

  onOpenedChanged: if (opened) {
    refresh()
    agentList.clearSelection()
    agentList.focusSearch()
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
    focusTarget: agentList
    contentWidth: panel.fittedContentWidth(Style.space(390))
    contentHeight: panel.fittedContentHeight(contentColumn.implicitHeight,
      Style.space(root.compactLayout ? 720 : 620))

    Column {
      id: contentColumn
      width: panel.contentWidth - Style.space(24)
      spacing: root.compactLayout ? Style.space(8) : Style.space(12)

      PanelHero {
        width: parent.width
        title: "Herdr"
        meta: {
          if (!root.online) return strings.t("hero.meta.offline")
          if (root.compactLayout) return ""
          return root.activeCount > 0 ? strings.t("hero.meta.moving") : strings.t("hero.meta.rest")
        }
        detail: root.heroDetail()
        foreground: root.foreground
        fontFamily: root.fontFamily

        iconComponent: Component {
          Text {
            text: "󰚩"
            textFormat: Text.PlainText
            color: root.statusColor
            font.family: root.fontFamily
            font.pixelSize: root.compactLayout ? Style.font.title : Style.font.display
          }
        }
      }

      // Compact keeps the active badge with the title, but gives the summary
      // its own row instead of squeezing it into PanelHero's two-line meta.
      // The inset matches PanelHero's icon slot, and the column gap plus this
      // padding keeps the badge clear of the text below it.
      Text {
        visible: root.online && root.compactLayout
        width: parent.width
        text: root.compactSummary().toUpperCase()
        textFormat: Text.PlainText
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
        font.letterSpacing: 1.2
        elide: Text.ElideRight
        leftPadding: Style.space(14) + Style.heroIconSlot
        topPadding: Style.space(2)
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
        visible: root.online && !root.compactLayout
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
        visible: root.online && !root.compactLayout
        foreground: root.foreground
      }

      AgentList {
        id: agentList
        visible: root.online
        width: parent.width
        agents: root.agents
        foreground: root.foreground
        urgent: root.urgent
        dim: root.dim
        runningColor: root.runningColor
        fontFamily: root.fontFamily
        remoteEnabled: root.remoteEnabled
        sessionsEnabled: root.sessionsEnabled
        fallbackLabel: strings.t("agent.fallback")
        layoutMode: root.layoutMode
        homeDirectory: Quickshell.env("HOME") || ""
        onAgentActivated: function(agent) { root.focusAgent(agent) }
        onCloseRequested: root.close()
        onLayoutChangeRequested: root.cycleLayout()
        onPanelSwitchRequested: function(direction) { root.switchPanel(direction) }
        onRefreshRequested: root.refresh()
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
}
