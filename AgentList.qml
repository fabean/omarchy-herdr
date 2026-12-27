import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ListLogic.js" as Logic

// The agent list: search line, grouping, and keyboard triage. Self-contained so
// tests/harness can render it offscreen with fixture records; the panel embeds
// it and only supplies the herd and the theme. docs/agent-list.md is the spec.
Item {
  id: root

  property var agents: []
  property color foreground: Commons.Color.foreground
  property color urgent: Commons.Color.urgent
  property color dim: Util.mix(Commons.Color.muted, foreground, 0.65)
  property color runningColor: Commons.Color.accent
  property string fontFamily: Style.font.family
  property bool remoteEnabled: false
  property bool sessionsEnabled: false
  property string fallbackLabel: "Agent"
  property string layoutMode: "compact"
  property string homeDirectory: ""
  readonly property string normalizedLayout: Logic.normalizeLayout(layoutMode)
  readonly property bool compactLayout: normalizedLayout === "compact"

  property string filterText: ""
  property int groupMode: 0
  property string selectedKey: ""

  // Diagnostics: how many row delegates exist because of a rebuild. A poll that
  // changes only statuses must leave this alone.
  property int delegateCreations: 0
  property int rebuilds: 0

  readonly property var groupModes: ["attention", "repo", "workspace", "program", "session"]
  readonly property string groupModeName: groupModes[groupMode]
  readonly property string locale: Commons.I18n.formatLocale
  readonly property int rowHeight: Style.space(46)
  readonly property int sectionHeight: Style.space(26)
  readonly property int listSpacing: Style.space(2)
  readonly property int listHeight: Logic.listHeight(rowModel.count, sectionTotal,
    rowHeight, sectionHeight, listSpacing, Style.space(compactLayout ? 460 : 340))
  readonly property string emptyStateText: {
    if (agents.length === 0) return strings.t("list.empty.herd")
    return strings.t("list.empty.filter").arg(filterText)
  }

  signal agentActivated(var agent)
  signal closeRequested()
  signal layoutChangeRequested()
  signal panelSwitchRequested(int direction)
  signal refreshRequested()

  implicitWidth: contentColumn.implicitWidth
  implicitHeight: contentColumn.implicitHeight

  property var agentsByKey: ({})
  property var sectionCounts: ({})
  property int sectionTotal: 0
  property string modelSignature: ""

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  ListModel { id: rowModel }

  onAgentsChanged: rebuildModel()

  // The panel focuses this item; the search line is what should hold the keys.
  onActiveFocusChanged: if (activeFocus) filterInput.forceActiveFocus()

  function sectionFor(agent) {
    switch (groupModeName) {
      case "repo": return String(agent.repo || "") || strings.t("list.group.none")
      case "workspace": return String(agent.workspace || "") || Logic.placeLabel(agent, strings.t("list.group.none"))
      case "program": return String(agent.agent || "") || strings.t("list.group.none")
      case "session": return Logic.placeLabel(agent, strings.t("list.group.none"))
      default: return attentionSection(String(agent.status || "unknown"))
    }
  }

  function attentionSection(status) {
    if (status === "blocked" || status === "error") return strings.t("list.group.attention")
    if (status === "working") return strings.t("list.group.working")
    if (status === "done") return strings.t("list.group.done")
    if (status === "idle") return strings.t("list.group.idle")
    return strings.t("list.group.other")
  }

  function agentLabel(agent) {
    return Logic.agentLabel(agent, remoteEnabled, sessionsEnabled, fallbackLabel)
  }

  function rebuildModel() {
    var built = Logic.buildRows(agents, filterText, locale, sectionFor)
    agentsByKey = built.lookup
    sectionCounts = built.counts
    sectionTotal = Object.keys(built.counts).length
    if (built.signature === modelSignature) return
    modelSignature = built.signature
    rebuilds += 1
    rowModel.clear()
    if (built.rows.length > 0) rowModel.append(built.rows)
  }

  function visibleKeys() {
    var keys = []
    for (var i = 0; i < rowModel.count; i++) keys.push(String(rowModel.get(i).key))
    return keys
  }

  // Opening the panel must not make the first agent look chosen. Enter still
  // activates the first row when nothing is selected, and the first arrow key
  // establishes a visible keyboard cursor.
  function clearSelection() {
    selectedKey = ""
    agentList.currentIndex = -1
    if (rowModel.count > 0) agentList.positionViewAtIndex(0, ListView.Beginning)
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
      agentActivated(agent)
      return
    }
    var keys = visibleKeys()
    if (keys.length > 0) {
      selectedKey = keys[0]
      agentList.currentIndex = 0
      agentActivated(agentsByKey[selectedKey])
      return
    }
    refreshRequested()
  }

  // FilterInput forwards every key here first; whatever is not handled is typed
  // into the search line.
  function handleKey(event) {
    if (event.key === Qt.Key_Escape) {
      if (filterText !== "") setFilter("")
      else closeRequested()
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
      panelSwitchRequested(event.key === Qt.Key_Backtab ? -1 : 1)
      event.accepted = true
      return
    }
    if (event.modifiers & Qt.ControlModifier) {
      if (event.key === Qt.Key_G) { cycleGroup(); event.accepted = true; return }
      if (event.key === Qt.Key_L) { layoutChangeRequested(); event.accepted = true; return }
      if (event.key === Qt.Key_R) { refreshRequested(); event.accepted = true; return }
    }
    if (Util.editsFilter(event, filterText)) {
      setFilter(Util.editedFilter(event, filterText))
      event.accepted = true
    }
  }

  function focusSearch() {
    Qt.callLater(function() {
      filterInput.forceActiveFocus()
      revealSelection()
    })
  }

  Column {
    id: contentColumn
    width: root.width
    spacing: Style.space(8)

    Row {
      width: parent.width
      height: Style.space(30)
      spacing: Style.space(8)

      Item {
        id: searchBox
        width: Math.max(0, parent.width - groupChip.width - layoutButton.width - parent.spacing * 2)
        height: parent.height

        Text {
          id: searchIcon
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          text: "󰍉"
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }

        FilterInput {
          id: filterInput
          anchors.left: searchIcon.right
          anchors.leftMargin: Style.space(6)
          anchors.right: parent.right
          anchors.rightMargin: clearFilter.visible ? clearFilter.width + Style.space(4) : 0
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          keyHandler: keyHandler
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          onTextChanged: root.setFilter(text)
        }

        PanelActionButton {
          id: clearFilter
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: root.filterText !== ""
          iconText: "✕"
          fontSize: Style.font.bodySmall
          tooltipText: strings.t("list.clear")
          foreground: root.foreground
          fontFamily: root.fontFamily
          onClicked: {
            root.setFilter("")
            root.focusSearch()
          }
        }

        Text {
          anchors.left: filterInput.left
          anchors.right: filterInput.right
          anchors.top: filterInput.top
          anchors.bottom: filterInput.bottom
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
        width: Math.min(groupChipLabel.implicitWidth + groupChevron.implicitWidth + Style.space(24),
          Math.max(Style.space(120), parent.width - Style.space(190)))
        height: parent.height
        radius: Style.cornerRadius
        border.width: Style.spacing.hairline
        border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.14)
        color: groupChipMouse.containsMouse
          ? Style.selectedFillFor(root.foreground, root.runningColor)
          : Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)

        Text {
          id: groupChipLabel
          anchors.left: parent.left
          anchors.leftMargin: Style.space(7)
          anchors.right: groupChevron.left
          anchors.rightMargin: Style.space(4)
          anchors.verticalCenter: parent.verticalCenter
          text: strings.t("list.groupButton").arg(strings.t("list.mode." + root.groupModeName))
          textFormat: Text.PlainText
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }

        Text {
          id: groupChevron
          anchors.right: parent.right
          anchors.rightMargin: Style.space(7)
          anchors.verticalCenter: parent.verticalCenter
          text: "󰅀"
          textFormat: Text.PlainText
          color: root.dim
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

        PanelToolTip {
          visible: groupChipMouse.containsMouse
          text: strings.t("list.groupTooltip")
          fontFamily: root.fontFamily
        }
      }

      PanelActionButton {
        id: layoutButton
        size: parent.height
        iconText: root.compactLayout ? "󰹬" : "󱒈"
        tooltipText: strings.t("list.layoutTooltip")
          .arg(strings.t("list.layout." + root.normalizedLayout))
          .arg(strings.t("list.layout." + Logic.nextLayout(root.normalizedLayout)))
        foreground: root.foreground
        hoverColor: root.runningColor
        fontFamily: root.fontFamily
        onClicked: root.layoutChangeRequested()
      }
    }

    PanelSectionHeader {
      width: parent.width
      text: root.filterText === ""
        ? strings.t("panel.agents").arg(Commons.I18n.formatNumber(rowModel.count))
        : strings.t("panel.agentsFiltered").arg(Commons.I18n.formatNumber(rowModel.count))
          .arg(Commons.I18n.formatNumber(root.agents.length))
      foreground: root.foreground
      fontFamily: root.fontFamily
    }

    ListView {
      id: agentList
      visible: rowModel.count > 0
      width: parent.width
      height: root.listHeight
      clip: true
      model: rowModel
      spacing: root.listSpacing
      boundsBehavior: Flickable.StopAtBounds
      currentIndex: -1

      section.property: "section"
      section.criteria: ViewSection.FullString
      section.delegate: Component {
        Item {
          required property string section
          width: ListView.view ? ListView.view.width : 0
          height: root.sectionHeight

          Text {
            anchors.left: parent.left
            anchors.leftMargin: Style.space(4)
            anchors.right: sectionCount.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: section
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
            text: Commons.I18n.formatNumber(root.sectionCounts[section] || 0)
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
      visible: rowModel.count === 0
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
      visible: rowModel.count > 0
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

  Item {
    id: keyHandler
    anchors.fill: parent
    Keys.onPressed: function(event) { root.handleKey(event) }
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

    Component.onCompleted: root.delegateCreations += 1

    MouseArea {
      id: agentRowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        root.selectedKey = agentRow.key
        root.agentActivated(agentRow.agent)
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
      anchors.right: agentStatus.visible ? agentStatus.left : parent.right
      anchors.rightMargin: agentStatus.visible ? Style.space(12) : Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)

      Text {
        width: parent.width
        text: (agentRow.agent.focused === true ? strings.t("list.focused") + " · " : "")
          + root.agentLabel(agentRow.agent)
        textFormat: Text.PlainText
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.bold: agentRow.agent.focused === true || agentRow.status === "blocked" || agentRow.status === "error"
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
      visible: root.statusLabelVisible(agentRow.status)
      text: root.statusLabel(agentRow.status)
      textFormat: Text.PlainText
      color: root.agentColor(agentRow.status, root.dim)
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: agentRow.status === "blocked" || agentRow.status === "error"
    }
  }

  // Rendering helpers shared with the panel's tooltip.
  function statusGlyph(status) {
    if (status === "working") return "󰐊"
    if (status === "blocked") return ""
    if (status === "error") return ""
    if (status === "done") return ""
    if (status === "idle") return "󰒲"
    return "?"
  }

  function statusLabel(status) {
    var name = String(status || "unknown")
    var fallback = name.charAt(0).toUpperCase() + name.slice(1)
    return strings.t("status." + name, fallback)
  }

  // Attention sections already name Working, Done, and Idle. Keep the row label
  // when it adds information: Needs you still distinguishes Blocked from Error,
  // and Other still names an unclassified status. Other grouping modes always
  // need the row-level status.
  function statusLabelVisible(status) {
    if (groupModeName !== "attention") return true
    return attentionSection(status) !== statusLabel(status)
  }

  function agentColor(status, fallback) {
    if (status === "blocked" || status === "error") return urgent
    if (status === "working") return runningColor
    return fallback
  }

  function agentDetail(agent) {
    if (!agent || typeof agent !== "object") return ""
    return Logic.agentDetail(agent, homeDirectory, compactLayout)
  }
}
