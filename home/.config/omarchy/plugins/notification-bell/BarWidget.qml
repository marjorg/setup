import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// A bell that lists the notifications that went by unanswered. A third-party
// widget is handed no shell object, so it can't reach the daemon's service;
// it reads the daemon's history file instead. The daemon's own history replay
// brings cards back however often they were cleared, which is why the bell
// keeps its own "cleared up to" mark rather than calling that.
BarWidget {
  id: root
  moduleName: "notification-bell"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // The daemon keeps its state under $HOME whatever XDG_STATE_HOME says.
  readonly property string historyPath: Quickshell.env("HOME") + "/.local/state/omarchy/notifications/history.json"
  readonly property string clearedPath: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/omarchy/notification-bell/cleared"

  property var entries: []
  property double clearedTs: 0
  readonly property var missed: Model.missed(entries, clearedTs)
  readonly property var rows: missed.slice(0, Model.MAX_ROWS)

  property bool popupOpen: false
  function close() { popupOpen = false }

  function clear() {
    var ts = Date.now() / 1000
    // Each monitor's bar has its own bell; they all empty at once.
    var peers = bar && typeof bar.moduleWidgets === "function" ? bar.moduleWidgets(moduleName) : []
    for (var i = 0; i < peers.length; i++) if (peers[i]) peers[i].clearedTs = ts
    root.clearedTs = ts
    if (bar) bar.run('d="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/notification-bell" && mkdir -p "$d" && printf %s '
      + ts.toFixed(3) + ' > "$d/cleared"')
  }

  function timeText(ts) {
    return new Date(ts * 1000).toLocaleString(Qt.locale(Commons.I18n.formatLocale), "HH:mm")
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  FileView {
    path: root.historyPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.entries = Model.parseHistory(text())
    onLoadFailed: root.entries = []
  }

  FileView {
    path: root.clearedPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.clearedTs = Math.max(root.clearedTs, Model.parseCleared(text()))
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.missed.length > 0 ? "\u{F116B}" : "\u{F009C}"
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        if (root.bar) root.bar.run("omarchy-shell notifications toggleDnd")
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Item {
        width: parent.width
        height: Math.max(title.implicitHeight, clearButton.implicitHeight)

        Text {
          id: title
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }

        Button {
          id: clearButton
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: root.missed.length > 0
          text: strings.t("clear")
          foreground: Commons.Color.popups.text
          bordered: true
          onClicked: { root.clear(); root.close() }
        }
      }

      Text {
        visible: root.missed.length === 0
        textFormat: Text.PlainText
        text: strings.t("empty")
        color: Commons.Color.popups.text
        opacity: 0.6
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Repeater {
        model: root.rows

        Column {
          id: row
          required property var modelData
          width: column.width
          spacing: Style.space(2)

          Item {
            width: parent.width
            height: summary.implicitHeight

            Text {
              id: summary
              anchors.left: parent.left
              anchors.right: time.left
              anchors.rightMargin: Style.space(8)
              textFormat: Text.PlainText
              text: row.modelData.summary || row.modelData.body
              elide: Text.ElideRight
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Text {
              id: time
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: root.timeText(row.modelData.ts)
              color: Commons.Color.popups.text
              opacity: 0.6
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
          }

          Text {
            visible: row.modelData.summary !== "" && row.modelData.body !== ""
            width: parent.width
            textFormat: Text.PlainText
            text: row.modelData.body
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
            color: Commons.Color.popups.text
            opacity: 0.8
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }
      }

      Text {
        visible: root.missed.length > root.rows.length
        textFormat: Text.PlainText
        text: strings.t("more").arg(Commons.I18n.formatNumber(root.missed.length - root.rows.length))
        color: Commons.Color.popups.text
        opacity: 0.6
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }
    }
  }
}
