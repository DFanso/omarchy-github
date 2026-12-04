import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// GitHub: open PRs + unread notifications in the bar; click for the
// contribution heatmap, your PRs with CI state, review requests and
// notifications. Left-click opens the panel, right-click cycles the bar
// reading, middle-click opens github.com/notifications.
Panel {
  id: root
  moduleName: "dfanso.github"
  ipcTarget: "dfanso.github"

  readonly property string chipGlyph: "\uf09b"
  readonly property string showMode: Model.normalizeShowMode(setting("show", "both"))
  readonly property int intervalMs: Math.max(60, Math.min(3600, Number(setting("intervalSec", 120)) || 120)) * 1000
  readonly property bool alertNotifs: setting("alertNotifications", true) !== false
  readonly property bool alertCi: setting("alertCi", true) !== false
  readonly property int listLimit: Math.max(1, Math.min(20, Number(setting("listLimit", 5)) || 5))
  readonly property string scriptPath: decodeURIComponent(Qt.resolvedUrl("github.sh").toString().replace(/^file:\/\//, ""))

  property var gh: null           // last good parse
  property string fetchError: ""         // "", "nogh", "fetch"
  property bool loading: false
  property double fetchedAt: 0
  property double now: Date.now()
  property var seen: null           // notification id -> updatedAt
  property var ciMap: null          // pr key -> ci state
  property string hoverDay: ""

  readonly property int prCount: gh ? gh.mine.count : 0
  readonly property int unread: gh && gh.notifs ? Model.unreadCount(gh.notifs) : 0
  readonly property var streak: gh ? Model.streaks(gh.days) : ({ current: 0, longest: 0 })
  readonly property var weeks: gh ? Model.weekColumns(gh.days, 53) : []

  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(fg, 1.4)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function fmt(value) { return Commons.I18n.formatNumber(value, 0) }

  function ageText(iso) {
    var a = Model.age(iso, root.now)
    return a ? strings.t("age." + a.unit).arg(fmt(a.value)) : ""
  }

  function toneColor(tone) {
    if (tone === 1) return Commons.Color.accent
    if (tone === 2) return Commons.Color.urgent
    return root.dim
  }

  readonly property string barLabel: {
    if (!gh && fetchError) return "!"
    if (showMode === "icon" || !gh) return ""
    if (showMode === "prs") return fmt(prCount)
    if (showMode === "notifications") return fmt(unread)
    return unread > 0 ? strings.t("barBoth").arg(fmt(prCount)).arg(fmt(unread)) : fmt(prCount)
  }

  readonly property string heroMeta: {
    if (fetchError === "nogh") return strings.t("error.nogh")
    if (fetchError && !gh) return strings.t("error.fetch")
    if (!gh) return strings.t("loading")
    var who = strings.t("login").arg(gh.login)
    if (loading) return strings.t("metaRefreshing").arg(who)
    return strings.t("metaUpdated").arg(who).arg(ageText(new Date(fetchedAt).toISOString()))
  }

  function refresh() {
    if (fetchProc.running) return
    root.loading = true
    fetchProc.running = true
  }

  function ingest(raw) {
    root.loading = false
    root.now = Date.now()
    var next = Model.parseOutput(raw)
    if (!next) { root.fetchError = "fetch"; return }
    root.fetchError = next.error
    if (next.error) return
    if (next.notifs === null && root.gh) next.notifs = root.gh.notifs
    var diff = Model.diffAlerts(root.seen, root.ciMap, next)
    root.seen = diff.seen
    root.ciMap = diff.ciMap
    root.gh = next
    root.fetchedAt = Date.now()
    if (root.alertNotifs) {
      if (diff.notifs.length > 3) {
        notify(strings.t("alert.manyTitle"), strings.tn("alert.many", diff.notifs.length).arg(fmt(diff.notifs.length)), "https://github.com/notifications", "normal")
      } else {
        for (var i = 0; i < diff.notifs.length; i++) {
          var n = diff.notifs[i]
          notify(strings.t("alert.notifTitle").arg(n.repo), n.title, n.url, "normal")
        }
      }
    }
    if (root.alertCi) {
      for (var j = 0; j < diff.ci.length; j++) {
        var p = diff.ci[j]
        var ok = p.ci === "SUCCESS"
        notify(strings.t(ok ? "alert.ciPassed" : "alert.ciFailed").arg(p.repo + "#" + p.number), p.title, p.url, ok ? "normal" : "critical")
      }
    }
  }

  // Desktop alert through Omarchy's notification command. Every value is a
  // separate argv entry (no shell), the body is markup-escaped, and the click
  // action only ever opens a validated https://github.com URL.
  function notify(headline, body, url, urgency) {
    var args = ["omarchy-notification-send", "--app-name", "GitHub", "-g", root.chipGlyph, "-u", urgency,
                Model.escapeMarkup(headline), Model.escapeMarkup(body) || " "]
    var safe = Model.githubUrl(url)
    if (safe) args = args.concat(["--exec", "xdg-open", safe])
    Quickshell.execDetached(args)
  }

  function openUrl(url) {
    var safe = Model.githubUrl(url) || (url === "https://github.com/notifications" || url === "https://github.com/pulls" ? url : "")
    if (safe) Qt.openUrlExternally(safe)
    root.close()
  }

  function openNotif(n) {
    markRead(n.id)
    openUrl(n.url)
  }

  function markRead(id) {
    var tid = Model.threadId(id)
    if (!tid || !root.gh || !root.gh.notifs) return
    Quickshell.execDetached(["gh", "api", "-X", "PATCH", "notifications/threads/" + tid])
    root.gh = Object.assign({}, root.gh, { notifs: root.gh.notifs.map(function(n) {
      return n.id === tid ? Object.assign({}, n, { unread: false }) : n
    }) })
  }

  function markAllRead() {
    if (!root.gh || !root.gh.notifs) return
    Quickshell.execDetached(["gh", "api", "-X", "PUT", "notifications", "-F", "read=true"])
    root.gh = Object.assign({}, root.gh, { notifs: root.gh.notifs.map(function(n) {
      return Object.assign({}, n, { unread: false })
    }) })
  }

  function cycleShow() {
    root.settings = Object.assign({}, root.settings, { show: Model.nextShowMode(root.showMode) })
    if (root.bar && root.bar.shell) root.bar.shell.updateEntryInline(root.moduleName, root.settings)
  }

  onOpenedChanged: if (opened) { root.now = Date.now(); if (Date.now() - root.fetchedAt > 30000) refresh() }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Process {
    id: fetchProc
    command: ["bash", root.scriptPath]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.ingest(text) }
    onExited: function(code) { if (root.loading) root.loading = false }
  }

  Timer {
    interval: root.intervalMs
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refresh()
  }

  // Keeps relative ages fresh while the panel is up.
  Timer {
    interval: 30000
    running: root.opened
    repeat: true
    onTriggered: root.now = Date.now()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.chipGlyph
    labelText: root.barLabel !== "" && !vertical ? root.barLabel : ""
    slotSize: labelText === "" ? Style.bar.iconSlot
      : Math.max(Style.bar.iconSlot, canvasSize + labelMeasure.implicitWidth + Style.space(4) + Style.space(12))
    tooltipText: ""
    onPressed: function(b) {
      if (b === Qt.RightButton) root.cycleShow()
      else if (b === Qt.MiddleButton) root.openUrl("https://github.com/notifications")
      else root.toggle()
    }
  }

  // Measures the bar label so the slot fits icon + label.
  Text {
    id: labelMeasure
    visible: false
    textFormat: Text.PlainText
    text: button.labelText
    font.family: button.fontFamily
    font.pixelSize: button.fontSize
  }

  // Unread dot on the icon's top-right (the icon sits after the label).
  Rectangle {
    readonly property real labelW: button.labelText === "" ? 0 : labelMeasure.implicitWidth + Style.space(4)
    visible: root.unread > 0
    width: Style.space(5)
    height: width
    radius: width / 2
    color: Commons.Color.urgent
    x: (button.width - (button.canvasSize + labelW)) / 2 + labelW + button.canvasSize - width
    y: (button.height - button.canvasSize) / 2
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(460))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      anchors.fill: parent
      implicitHeight: Math.min(column.implicitHeight, Style.space(720))
      onActivateRequested: root.openUrl("https://github.com/notifications")
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r" || t === "R") root.refresh()
        else if (t === "m" || t === "M") root.markAllRead()
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { id: scroll; policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width - (flick.interactive ? scroll.width + Style.space(6) : 0)
          spacing: Style.space(14)

          // ---------- Hero ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight, heroValue.implicitHeight)

            PlainText {
              id: heroIcon
              text: root.chipGlyph
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: heroValue.left
              anchors.rightMargin: Style.space(10)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              PlainText {
                text: strings.t("title")
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }
              PlainText {
                text: root.heroMeta.toUpperCase()
                color: root.fetchError && !root.gh ? Commons.Color.urgent : root.dim
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
                elide: Text.ElideRight
                width: parent.width
              }
            }

            Column {
              id: heroValue
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: !!root.gh
              PlainText {
                anchors.right: parent.right
                text: root.fmt(root.streak.current)
                font.pixelSize: Style.font.displayLarge
                font.bold: true
                color: root.streak.current > 0 ? Commons.Color.accent : root.fg
              }
              PlainText {
                anchors.right: parent.right
                text: strings.t("dayStreak").toUpperCase()
                color: root.dim
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
              }
            }
          }

          // ---------- Heatmap ----------
          Column {
            width: parent.width
            spacing: Style.space(6)
            visible: root.weeks.length > 0

            Item {
              id: heat
              width: parent.width
              readonly property real gap: Math.max(1, Style.space(2))
              readonly property int cols: Math.max(1, root.weeks.length)
              readonly property real cell: Math.max(2, (width - (cols - 1) * gap) / cols)
              height: cell * 7 + gap * 6

              Canvas {
                id: heatCanvas
                anchors.fill: parent
                property var weeks: root.weeks
                property color tint: Commons.Color.accent
                property color base: root.fg
                onWeeksChanged: requestPaint()
                onTintChanged: requestPaint()
                onBaseChanged: requestPaint()
                onWidthChanged: requestPaint()
                onPaint: {
                  var ctx = getContext("2d")
                  ctx.reset()
                  var alphas = [0, 0.3, 0.55, 0.78, 1.0]
                  var c = heat.cell, g = heat.gap, r = Math.min(2, c / 4)
                  for (var w = 0; w < weeks.length; w++) {
                    for (var d = 0; d < 7; d++) {
                      var day = weeks[w][d]
                      if (!day) continue
                      ctx.fillStyle = day.level === 0
                        ? Qt.rgba(base.r, base.g, base.b, 0.08)
                        : Qt.rgba(tint.r, tint.g, tint.b, alphas[day.level])
                      var x = w * (c + g), y = d * (c + g)
                      ctx.beginPath()
                      ctx.roundedRect(x, y, c, c, r, r)
                      ctx.fill()
                    }
                  }
                }
              }

              MouseArea {
                anchors.fill: parent
                hoverEnabled: true
                onExited: root.hoverDay = ""
                onPositionChanged: function(mouse) {
                  var w = Math.floor(mouse.x / (heat.cell + heat.gap))
                  var d = Math.floor(mouse.y / (heat.cell + heat.gap))
                  var day = w >= 0 && w < root.weeks.length && d >= 0 && d < 7 ? root.weeks[w][d] : null
                  root.hoverDay = day
                    ? strings.tn("heat.day", day.count).arg(root.fmt(day.count)).arg(
                        new Date(day.date + "T12:00:00").toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "ddd d MMM yyyy"))
                    : ""
                }
              }
            }

            Item {
              width: parent.width
              implicitHeight: heatCaption.implicitHeight
              PlainText {
                id: heatCaption
                anchors.left: parent.left
                anchors.right: legend.left
                anchors.rightMargin: Style.space(8)
                elide: Text.ElideRight
                text: root.hoverDay !== "" ? root.hoverDay
                  : (root.gh ? strings.tn("heat.total", root.gh.total).arg(root.fmt(root.gh.total))
                      + "  ·  " + strings.t("heat.best").arg(root.fmt(root.streak.longest)) : "")
                font.pixelSize: Style.font.caption
                opacity: 0.7
              }
              Row {
                id: legend
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Math.max(1, Style.space(2))
                Repeater {
                  model: [0.08, 0.3, 0.55, 0.78, 1.0]
                  Rectangle {
                    width: Style.space(8); height: width; radius: 2
                    color: index === 0 ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, modelData)
                      : Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, modelData)
                  }
                }
              }
            }
          }

          // ---------- My PRs ----------
          PrSection {
            title: strings.t("section.mine").arg(root.fmt(root.prCount))
            prs: root.gh ? root.gh.mine.prs : []
            emptyText: strings.t("empty.mine")
            showAuthor: false
          }

          // ---------- Review requests ----------
          PrSection {
            title: strings.t("section.reviews").arg(root.fmt(root.gh ? root.gh.reviews.count : 0))
            prs: root.gh ? root.gh.reviews.prs : []
            emptyText: strings.t("empty.reviews")
            showAuthor: true
          }

          // ---------- Notifications ----------
          Column {
            width: parent.width
            spacing: Style.space(4)
            visible: !!root.gh

            PanelSeparator { foreground: root.fg }
            Item {
              width: parent.width
              implicitHeight: notifHeader.implicitHeight
              PanelSectionHeader {
                id: notifHeader
                anchors.left: parent.left
                text: strings.tn("section.notifs", root.unread).arg(root.fmt(root.unread))
                foreground: root.fg
                fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
              }
              LinkText {
                anchors.right: parent.right
                anchors.verticalCenter: notifHeader.verticalCenter
                visible: root.unread > 0
                label: strings.t("markAllRead")
                onClicked: root.markAllRead()
              }
            }

            PlainText {
              visible: !!root.gh && root.gh.notifs && root.gh.notifs.length === 0
              text: strings.t("empty.notifs")
              opacity: 0.6
              font.pixelSize: Style.font.bodySmall
            }

            Repeater {
              model: root.gh && root.gh.notifs ? root.gh.notifs.slice(0, root.listLimit) : []
              Row_ {
                glyph: modelData.type === "PullRequest" ? "\uf407" : (modelData.type === "Issue" ? "\uf41b" : (modelData.type === "Release" ? "\uf412" : "\uf0f3"))
                glyphColor: modelData.unread ? Commons.Color.accent : root.dim
                title: modelData.title
                subtitle: strings.t("notifMeta").arg(modelData.repo).arg(modelData.reason.replace(/_/g, " ")).arg(root.ageText(modelData.updatedAt))
                dimmed: !modelData.unread
                onClicked: root.openNotif(modelData)
              }
            }
          }

          // ---------- Actions ----------
          Row {
            width: parent.width
            spacing: Style.space(8)
            ActionButton { text: strings.t("openInbox"); onClicked: root.openUrl("https://github.com/notifications") }
            ActionButton { text: strings.t("openPulls"); onClicked: root.openUrl("https://github.com/pulls") }
            ActionButton { text: root.loading ? strings.t("refreshing") : strings.t("refresh"); onClicked: root.refresh() }
          }
        }
      }
    }
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: root.bar ? root.bar.fontFamily : Style.font.family
  }

  component ActionButton: Button {
    width: (parent.width - Style.space(16)) / 3
    fontSize: Style.font.bodySmall
    foreground: root.fg
    fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
    horizontalPadding: Style.spacing.controlPaddingX
    verticalPadding: Style.spacing.controlPaddingY + Style.space(2)
    bordered: true
  }

  component LinkText: PlainText {
    id: link
    property string label: ""
    signal clicked()
    text: label
    font.pixelSize: Style.font.caption
    opacity: linkMouse.containsMouse ? 1 : 0.6
    MouseArea {
      id: linkMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: link.clicked()
    }
  }

  // One clickable list row: glyph, title, dim subtitle.
  component Row_: Item {
    id: row
    property string glyph: ""
    property color glyphColor: root.fg
    property string title: ""
    property string subtitle: ""
    property bool dimmed: false
    signal clicked()

    width: parent.width
    implicitHeight: rowText.implicitHeight + Style.space(10)

    Rectangle {
      anchors.fill: parent
      anchors.leftMargin: -Style.space(6)
      anchors.rightMargin: -Style.space(6)
      radius: Style.cornerRadius
      color: rowMouse.containsMouse ? Style.hoverFill : "transparent"
    }

    PlainText {
      id: rowGlyph
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.topMargin: Style.space(5)
      width: Style.space(18)
      text: row.glyph
      color: row.glyphColor
      font.pixelSize: Style.font.body
    }

    Column {
      id: rowText
      anchors.left: rowGlyph.right
      anchors.leftMargin: Style.space(6)
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(1)
      opacity: row.dimmed ? 0.55 : 1
      PlainText {
        width: parent.width
        text: row.title
        elide: Text.ElideRight
        font.pixelSize: Style.font.bodySmall
      }
      PlainText {
        width: parent.width
        text: row.subtitle
        elide: Text.ElideRight
        color: root.dim
        font.pixelSize: Style.font.caption
      }
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: row.clicked()
    }
  }

  component PrSection: Column {
    id: sec
    property string title: ""
    property var prs: []
    property string emptyText: ""
    property bool showAuthor: false

    width: parent.width
    spacing: Style.space(4)
    visible: !!root.gh

    PanelSeparator { foreground: root.fg }
    PanelSectionHeader {
      text: sec.title
      foreground: root.fg
      fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
    }
    PlainText {
      visible: sec.prs.length === 0
      text: sec.emptyText
      opacity: 0.6
      font.pixelSize: Style.font.bodySmall
    }
    Repeater {
      model: sec.prs.slice(0, root.listLimit)
      Row_ {
        glyph: Model.ciGlyph(modelData.ci)
        glyphColor: root.toneColor(Model.ciTone(modelData.ci))
        title: modelData.title
        subtitle: {
          var parts = [modelData.repo + "#" + modelData.number]
          if (sec.showAuthor && modelData.author) parts.push(strings.t("login").arg(modelData.author))
          if (modelData.draft) parts.push(strings.t("review.draft"))
          else if (modelData.review) parts.push(strings.t("review." + modelData.review))
          parts.push(root.ageText(modelData.updatedAt))
          return parts.join("  ·  ")
        }
        onClicked: root.openUrl(modelData.url)
      }
    }
  }
}
