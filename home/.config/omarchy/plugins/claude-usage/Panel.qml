import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Claude Code's rate limits and per-model tokens in one bar panel. It reads
// the Claude record omarchy-agent-usage-update keeps for the Agents plugin,
// so it makes no network calls and handles no credentials of its own.
Panel {
  id: root
  moduleName: "claude-usage"
  ipcTarget: "claude-usage"
  manageIpc: false

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color track: Style.selectedFillFor(foreground, Commons.Color.accent)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property int refreshIntervalSec: Model.clamp(Number(setting("refreshIntervalSec", 900)) || 900, 60, 3600)
  readonly property bool showPercent: setting("showPercent", true) === true

  readonly property string usagePath: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/omarchy/agents/usage/claude.json"

  // Countdowns read this instead of Date.now() so they stay right while the panel sits open.
  property double nowMs: Date.now()
  property var record: null
  readonly property bool refreshing: updateProcess.running

  readonly property var limitWindows: Model.limits(record, nowMs)
  readonly property var headline: Model.headlineLimit(limitWindows)
  readonly property bool alarming: Model.fullestPercent(limitWindows) >= 0.9
  // Today, the last 7 days, and all time, from stats.py; the record alone
  // stands in until it answers, or if it can't run.
  property var helperStats: null
  property bool statsPending: false
  readonly property string statsScript: decodeURIComponent(String(Qt.resolvedUrl("stats.py")).replace(/^file:\/\//, ""))
  readonly property var periods: helperStats || Model.recordPeriods(record, nowMs)
  readonly property string modelsPeriod: {
    var value = String(setting("modelsPeriod", "week"))
    return Model.PERIODS.indexOf(value) >= 0 ? value : "week"
  }
  readonly property var modelsPeriodData: periods[modelsPeriod]
  readonly property var todayByModel: Model.modelTotals(periods.today.modelUsage)
  readonly property var modelRows: Model.models(modelsPeriodData.modelUsage, modelsPeriod === "today" ? null : todayByModel)
  readonly property var graphBars: Model.bars(modelsPeriodData.series)

  // Bucket labels follow the language picked in Omarchy, not the shell's start-up locale.
  function bucketText(start, format) {
    var d = Model.bucketDate(start)
    return d ? d.toLocaleString(Qt.locale(Commons.I18n.formatLocale), format) : ""
  }

  // The bucket's name in its tooltip.
  function bucketTitle(start) {
    if (root.modelsPeriod === "today") {
      var d = Model.bucketDate(start)
      if (!d) return ""
      var next = new Date(d.getTime() + 3600000)
      var locale = Qt.locale(Commons.I18n.formatLocale)
      return d.toLocaleString(locale, "HH:mm") + "–" + next.toLocaleString(locale, "HH:mm")
    }
    if (root.modelsPeriod === "week") return bucketText(start, "dddd d MMM")
    return Model.fill(t("graph.weekOf"), bucketText(start, "d MMM yyyy"))
  }

  // The short label under a bar, or "" where labels would crowd: a week's
  // date needs about three narrow bars' room, counted back from this week.
  function bucketLabel(start, index, total, slotWidth) {
    if (root.modelsPeriod === "today") return index % 6 === 0 ? bucketText(start, "HH") : ""
    if (root.modelsPeriod === "week") return bucketText(start, "ddd")
    var step = Math.max(1, Math.ceil(Style.space(52) / Math.max(1, slotWidth)))
    return (total - 1 - index) % step === 0 ? bucketText(start, "d MMM") : ""
  }

  // The bucket now is drawn solid; the rest a little softer.
  function bucketIsNow(start) {
    var d = Model.bucketDate(start)
    if (!d) return false
    var now = new Date(root.nowMs)
    if (root.modelsPeriod === "today") return d.getHours() === now.getHours() && Model.localDay(d.getTime()) === Model.localDay(root.nowMs)
    if (root.modelsPeriod === "week") return Model.localDay(d.getTime()) === Model.localDay(root.nowMs)
    return root.nowMs >= d.getTime() && root.nowMs < d.getTime() + 7 * 86400000
  }
  readonly property double updatedMs: record ? Model.timeMs(record.updatedAt) : -1
  readonly property double recordAgeMs: updatedMs > 0 ? nowMs - updatedMs : Infinity
  readonly property string tierLabel: record ? Model.cleanText(record.tierLabel, 40) : ""
  readonly property string statusText: record ? Model.cleanText(record.usageStatusText, Model.MAX_TEXT) : ""
  readonly property string helpText: record ? Model.cleanText(record.authHelpText, Model.MAX_TEXT) : ""
  readonly property bool limitsStale: !!(record && record.limitsStale === true)
  readonly property double limitsFetchedMs: record ? Model.timeMs(record.limitsFetchedAt) : -1

  function t(key) { return strings.t(key) }
  function fmt(value, decimals) { return Commons.I18n.formatNumber(value, decimals) }
  function percentText(p) { return fmt(Math.round(p * 100)) + "%" }
  function tokensText(n) { return Model.compactTokens(n, root.fmt, root.t) }
  function durationText(ms) { return Model.duration(ms, root.fmt, root.t) }

  // The collector writes English window names; the common ones are translated.
  function limitTitle(label) {
    if (/^session/i.test(label)) return t("limit.session")
    if (/^weekly/i.test(label)) return t("limit.weekly")
    return label
  }

  readonly property string heroMeta: {
    if (refreshing) return t("status.refreshing")
    if (statusText !== "") return statusText
    if (!record) return t("status.noData")
    if (recordAgeMs < 60000) return t("status.updatedJustNow")
    return Model.fill(t("status.updatedAgo"), durationText(recordAgeMs))
  }

  // A forced refresh asks Anthropic again even when the last answer is seconds old.
  function refresh(force) {
    if (updateProcess.running) return
    updateProcess.command = force === true
      ? ["omarchy-agent-usage-update", "--force", "claude"]
      : ["omarchy-agent-usage-update", "claude"]
    updateProcess.running = true
  }

  function saveSetting(key, value) {
    var next = Object.assign({}, root.settings)
    next[key] = value
    root.settings = next
    if (root.bar && root.bar.shell) root.bar.shell.updateEntryInline(root.moduleName, root.settings)
  }

  function togglePercent() { saveSetting("showPercent", !root.showPercent) }

  // The models list remembers which period it shows.
  function setModelsPeriod(value) {
    if (Model.PERIODS.indexOf(value) >= 0 && value !== root.modelsPeriod) saveSetting("modelsPeriod", value)
  }

  function stepModelsPeriod(delta) {
    var i = Model.PERIODS.indexOf(root.modelsPeriod)
    setModelsPeriod(Model.PERIODS[Model.clamp(i + delta, 0, Model.PERIODS.length - 1)])
  }

  function periodLabel(key) { return t("period." + key) }

  // -1 is a count the source doesn't have.
  function countText(n) { return n < 0 ? "—" : fmt(n) }
  function periodTokensText(n) { return n < 0 ? "—" : tokensText(n) }

  function runStats() {
    if (statsProcess.running) {
      statsPending = true
      return
    }
    statsProcess.running = true
  }

  onOpenedChanged: {
    if (!opened) return
    nowMs = Date.now()
    usageFile.reload()
    runStats()
    if (recordAgeMs > 5 * 60000) refresh(false)
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.refresh(true); return "ok" }
  }

  FileView {
    id: usageFile
    path: root.usagePath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.record = Model.parseRecord(text())
      root.runStats()
    }
    onLoadFailed: root.record = null
  }

  // A failed run keeps the last good answer, or the record's stand-in.
  Process {
    id: statsProcess
    command: ["python3", "-I", root.statsScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseStats(text)
        if (parsed) root.helperStats = parsed
      }
    }
    onExited: {
      if (!root.statsPending) return
      root.statsPending = false
      Qt.callLater(root.runStats)
    }
  }

  // The updater replaces the record with an atomic mv, which a file watch can
  // miss, so the record is reread after every run too.
  Process {
    id: updateProcess
    onExited: usageFile.reload()
  }

  // The Agents plugin refreshes the same record on its own timer, so this
  // only runs the updater when the record is older than the interval.
  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: {
      root.nowMs = Date.now()
      // Past midnight, today and the last 7 days start over.
      if (root.helperStats && root.helperStats.day !== Model.localDay(root.nowMs)) root.runStats()
      if (root.recordAgeMs >= root.refreshIntervalSec * 1000) root.refresh(false)
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    active: root.alarming
    labelText: root.showPercent && !vertical && root.headline ? root.percentText(root.headline.percent) : ""
    tooltipText: ""
    iconComponent: Component {
      Item {
        ClaudeMark {
          x: (parent.width - width) / 2
          y: (parent.height - height) / 2
          size: button.iconSize
          color: root.alarming ? root.urgent : root.barForeground
        }
      }
    }
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) root.refresh(true)
      else if (buttonCode === Qt.RightButton) root.togglePercent()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      onActivateRequested: root.refresh(true)
      onMoveRequested: function(dx, dy) { if (dx !== 0) root.stepModelsPeriod(dx) }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(text, modifiers) { if (text === "r") root.refresh(true) }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(14)

        PanelHero {
          title: root.t("title")
          meta: root.heroMeta
          detail: root.tierLabel
          foreground: root.foreground
          fontFamily: root.fontFamily
          iconComponent: Component { ClaudeMark { size: Style.font.display } }
          trailingControl: Component {
            Text {
              visible: !!root.headline
              textFormat: Text.PlainText
              text: root.headline ? root.percentText(root.headline.percent) : ""
              color: root.alarming ? root.urgent : root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
              font.bold: true
            }
          }
        }

        // ---------- Limits ----------
        Column {
          width: parent.width
          spacing: Style.space(10)

          PanelSectionHeader {
            text: root.t("section.limits")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Repeater {
            model: root.limitWindows
            LimitRow {
              required property var modelData
              width: parent.width
              window: modelData
            }
          }

          Note {
            visible: root.limitWindows.length === 0
            text: root.helpText !== "" ? root.helpText : root.t("limit.none")
          }

          Note {
            visible: root.limitWindows.length > 0 && (root.limitsStale || root.helpText !== "")
            text: root.helpText !== "" ? root.helpText
              : root.limitsFetchedMs > 0 ? Model.fill(root.t("limit.stale"), root.durationText(root.nowMs - root.limitsFetchedMs)) : ""
          }
        }

        PanelSeparator { foreground: root.foreground }

        // ---------- Usage: today, the last 7 days, all time ----------
        Column {
          width: parent.width
          spacing: Style.space(10)

          PanelSectionHeader {
            text: root.t("section.usage")
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Column {
            id: usageTable
            width: parent.width
            spacing: Style.space(6)
            readonly property real labelWidth: width * 0.34
            readonly property real cellWidth: (width - labelWidth) / 3

            Row {
              Item { width: usageTable.labelWidth; height: 1 }
              Repeater {
                model: Model.PERIODS
                Cell {
                  required property var modelData
                  width: usageTable.cellWidth
                  text: root.periodLabel(modelData)
                  color: root.dim
                  font.pixelSize: Style.font.caption
                }
              }
            }

            UsageLine { labelWidth: usageTable.labelWidth; cellWidth: usageTable.cellWidth; label: root.t("stat.prompts"); field: "prompts" }
            UsageLine { labelWidth: usageTable.labelWidth; cellWidth: usageTable.cellWidth; label: root.t("stat.sessions"); field: "sessions" }
            UsageLine { labelWidth: usageTable.labelWidth; cellWidth: usageTable.cellWidth; label: root.t("stat.tokens"); field: "tokens" }
            UsageLine { labelWidth: usageTable.labelWidth; cellWidth: usageTable.cellWidth; label: root.t("stat.activeDays"); field: "activeDays" }
          }
        }

        PanelSeparator { foreground: root.foreground }

        // ---------- Models ----------
        Column {
          width: parent.width
          spacing: Style.space(12)

          Item {
            width: parent.width
            implicitHeight: Math.max(modelsHeader.implicitHeight, periodSwitch.implicitHeight)

            PanelSectionHeader {
              id: modelsHeader
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              text: root.t("section.models")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Row {
              id: periodSwitch
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(12)

              Repeater {
                model: Model.PERIODS
                PeriodChip {
                  required property var modelData
                  period: modelData
                }
              }
            }
          }

          Repeater {
            model: root.modelRows
            ModelRow {
              required property var modelData
              width: parent.width
              row: modelData
            }
          }

          Note {
            visible: root.modelRows.length === 0
            text: root.modelsPeriodData.modelUsage === null ? root.t("models.unavailable") : root.t("models.none")
          }

          UsageGraph {
            width: parent.width
            buckets: root.graphBars
          }
        }
      }
    }
  }

  // One limit window: its name, a meter, the share used, and the time to reset.
  component LimitRow: Item {
    id: limitRow
    property var window: null
    readonly property bool full: window && window.percent >= 0.9
    readonly property real resetIn: window && window.resetMs > 0 ? window.resetMs - root.nowMs : -1
    implicitHeight: Math.max(limitName.implicitHeight, limitReset.implicitHeight)

    HoverHandler { id: limitHover }

    PanelToolTip {
      visible: limitHover.hovered && !!limitRow.window
      text: !limitRow.window ? ""
        : limitRow.resetIn > 0 ? Model.fill(root.t("limit.resetsIn"), root.percentText(limitRow.window.percent), root.durationText(limitRow.resetIn))
        : Model.fill(root.t("limit.used"), root.percentText(limitRow.window.percent))
    }

    Text {
      id: limitName
      width: parent.width * 0.3
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: limitRow.window ? root.limitTitle(limitRow.window.label) : ""
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }

    Meter {
      anchors.left: limitName.right
      anchors.right: limitPercent.left
      anchors.rightMargin: Style.space(12)
      anchors.verticalCenter: parent.verticalCenter
      value: limitRow.window ? limitRow.window.percent : 0
      alarming: limitRow.full
    }

    TextMetrics { id: percentMetrics; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; text: "100%" }
    TextMetrics { id: resetMetrics; font.family: root.fontFamily; font.pixelSize: Style.font.bodySmall; text: "00h 00m" }

    Text {
      id: limitPercent
      width: Math.ceil(percentMetrics.advanceWidth)
      anchors.right: limitReset.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: limitRow.window ? root.percentText(limitRow.window.percent) : ""
      color: limitRow.full ? root.urgent : root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    Text {
      id: limitReset
      width: Math.ceil(resetMetrics.advanceWidth)
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: limitRow.resetIn > 0 ? root.durationText(limitRow.resetIn) : ""
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  // One model: its name, today's tokens, all-time tokens, and its share of the total.
  component ModelRow: Column {
    id: modelRow
    property var row: null
    spacing: Style.space(5)

    HoverHandler { id: modelHover }

    PanelToolTip {
      visible: modelHover.hovered && !!modelRow.row && modelRow.row.split
      text: !modelRow.row ? "" : Model.fill(root.t("models.breakdown"),
        root.tokensText(modelRow.row.input), root.tokensText(modelRow.row.output),
        root.tokensText(modelRow.row.cacheWrite), root.tokensText(modelRow.row.cacheRead))
    }

    Item {
      width: parent.width
      implicitHeight: Math.max(modelName.implicitHeight, modelTotal.implicitHeight)

      Text {
        id: modelName
        anchors.left: parent.left
        anchors.right: modelToday.left
        anchors.rightMargin: Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: modelRow.row ? modelRow.row.name : ""
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        elide: Text.ElideRight
      }

      Text {
        id: modelToday
        anchors.right: modelTotal.left
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        visible: !!modelRow.row && modelRow.row.today > 0
        textFormat: Text.PlainText
        text: modelRow.row ? Model.fill(root.t("models.today"), root.tokensText(modelRow.row.today)) : ""
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }

      Text {
        id: modelTotal
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: modelRow.row ? root.tokensText(modelRow.row.total) : ""
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
    }

    Meter {
      width: parent.width
      value: modelRow.row ? modelRow.row.share : 0
    }
  }

  // One row of the usage table: a stat across the three periods.
  component UsageLine: Row {
    id: line
    property string label: ""
    property string field: ""
    property real labelWidth: 0
    property real cellWidth: 0

    Cell {
      width: line.labelWidth
      horizontalAlignment: Text.AlignLeft
      text: line.label
      color: root.dim
    }

    Repeater {
      model: Model.PERIODS
      Cell {
        required property var modelData
        readonly property var periodData: root.periods[modelData]
        readonly property real value: periodData ? periodData[line.field] : -1
        width: line.cellWidth
        text: line.field === "tokens" ? root.periodTokensText(value) : root.countText(value)
        font.bold: true
      }
    }
  }

  component Cell: Text {
    textFormat: Text.PlainText
    horizontalAlignment: Text.AlignRight
    elide: Text.ElideRight
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.bodySmall
  }

  // Picks the period the models list shows.
  component PeriodChip: Text {
    id: chip
    property string period: ""
    readonly property bool selected: root.modelsPeriod === period
    textFormat: Text.PlainText
    text: root.periodLabel(period)
    color: selected || chipMouse.containsMouse ? root.foreground : root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
    font.bold: selected

    Rectangle {
      visible: chip.selected
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.bottom
      anchors.topMargin: Style.space(2)
      height: Math.max(1, Style.space(2))
      radius: height / 2
      color: root.foreground
    }

    MouseArea {
      id: chipMouse
      anchors.fill: parent
      anchors.margins: -Style.space(4)
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.setModelsPeriod(chip.period)
    }
  }

  // The active tab's tokens over time as vertical bars: today by hour, the
  // last 7 days by day, all time by week. Hover a bar for its models. A tab
  // switch rebuilds every bar, so the new graph just appears; nothing animates.
  component UsageGraph: Column {
    id: graph
    property var buckets: null
    readonly property var items: buckets || []
    readonly property real peak: Model.seriesPeak(items)
    readonly property real gap: items.length > 12 ? Style.space(2) : Style.space(6)
    // The bars share the whole width, however many there are.
    readonly property real barWidth: items.length > 0 ? (width - gap * (items.length - 1)) / items.length : 0
    spacing: Style.space(6)
    topPadding: Style.space(6)

    Item {
      width: parent.width
      implicitHeight: Math.max(graphTitle.implicitHeight, graphPeak.implicitHeight)

      Text {
        id: graphTitle
        anchors.left: parent.left
        textFormat: Text.PlainText
        text: root.t(root.modelsPeriod === "today" ? "graph.perHour" : root.modelsPeriod === "week" ? "graph.perDay" : "graph.perWeek")
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      Text {
        id: graphPeak
        anchors.right: parent.right
        visible: graph.peak > 0
        textFormat: Text.PlainText
        text: Model.fill(root.t("graph.peak"), root.tokensText(graph.peak))
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }
    }

    Note {
      visible: graph.buckets === null
      text: root.t("graph.unavailable")
    }

    Item {
      visible: graph.items.length > 0
      width: parent.width
      height: Style.space(72)

      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        height: parent.height
        spacing: graph.gap

        Repeater {
          model: graph.items

          Item {
            id: bar
            required property var modelData
            required property int index
            readonly property bool now: root.bucketIsNow(modelData.start)
            width: graph.barWidth
            height: parent.height

            HoverHandler { id: barHover }

            PanelToolTip {
              visible: barHover.hovered
              text: {
                var lines = [root.bucketTitle(bar.modelData.start) + "  " + root.tokensText(bar.modelData.tokens)]
                var models = Model.bucketModels(bar.modelData)
                for (var i = 0; i < models.length; i++) lines.push(models[i].name + "  " + root.tokensText(models[i].tokens))
                if (root.modelsPeriod === "today") lines.push(root.t("graph.hourNote"))
                return lines.join("\n")
              }
            }

            Rectangle {
              anchors.bottom: parent.bottom
              anchors.horizontalCenter: parent.horizontalCenter
              width: parent.width
              radius: Math.min(width / 2, Style.space(2))
              height: bar.modelData.tokens > 0
                ? Math.max(Style.space(3), parent.height * Model.clamp(bar.modelData.ratio, 0, 1))
                : Math.max(1, Style.space(2))
              color: bar.modelData.tokens > 0 ? root.foreground : root.track
              opacity: bar.modelData.tokens <= 0 || bar.now || barHover.hovered ? 1 : 0.65
            }
          }
        }
      }
    }

    Row {
      visible: graph.items.length > 0
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: graph.gap

      Repeater {
        model: graph.items

        Item {
          required property var modelData
          required property int index
          width: graph.barWidth
          height: barLabel.implicitHeight

          Text {
            id: barLabel
            anchors.horizontalCenter: parent.horizontalCenter
            textFormat: Text.PlainText
            text: root.bucketLabel(parent.modelData.start, parent.index, graph.items.length, graph.barWidth + graph.gap)
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }

  component Note: Text {
    width: parent ? parent.width : implicitWidth
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    color: root.dim
    font.family: root.fontFamily
    font.pixelSize: Style.font.caption
  }

  // Rounded track filled to the share used.
  component Meter: Item {
    id: meter
    property real value: 0
    property bool alarming: false
    implicitHeight: Math.max(Style.space(4), Math.round(Style.spacing.controlHeight * 0.14))

    Rectangle {
      id: meterTrack
      anchors.fill: parent
      radius: height / 2
      color: root.track
    }

    Rectangle {
      anchors.left: meterTrack.left
      anchors.verticalCenter: meterTrack.verticalCenter
      height: meterTrack.height
      radius: meterTrack.radius
      width: meterTrack.width * Model.clamp(meter.value, 0, 1)
      color: meter.alarming ? root.urgent : root.foreground

      Behavior on width {
        NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
      }
    }
  }
}
