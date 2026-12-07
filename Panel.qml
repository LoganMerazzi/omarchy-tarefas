import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

Panel {
  id: root
  moduleName: "logan.tarefas"
  ipcTarget: "logan.tarefas"
  manageIpc: false

  readonly property string helperPath: decodeURIComponent(Qt.resolvedUrl("tarefas.py").toString().replace(/^file:\/\//, ""))
  readonly property string dataFile: (Quickshell.env("XDG_DATA_HOME") || (Quickshell.env("HOME") + "/.local/share")) + "/tarefas/tarefas.json"

  // Settings
  readonly property int nagIntervalMin: intSetting("nagIntervalMin", 60, 5, 1440)
  readonly property int overdueIntervalMin: intSetting("overdueIntervalMin", 30, 5, 1440)
  readonly property int maxSnoozes: intSetting("maxSnoozes", 3, 0, 99)
  readonly property int snoozeMin: intSetting("snoozeMin", 60, 5, 1440)
  readonly property int quietStart: intSetting("quietStart", 22, 0, 23)
  readonly property int quietEnd: intSetting("quietEnd", 8, 0, 23)
  readonly property int nearHours: intSetting("nearHours", 24, 0, 336)
  readonly property int keepRemoteDays: intSetting("keepRemoteDays", 180, 0, 3650)

  // State from tarefas.py list
  property var pending: []
  property var done: []
  property int overdueCount: 0
  property int todayCount: 0
  property string lastError: ""
  property var syncState: null
  property var allTags: []
  property string filterTag: ""
  readonly property var visiblePending: filterTag === "" ? pending
    : pending.filter(function(t) { return (t.tags || []).indexOf(filterTag) >= 0 })
  property var preview: null
  // Tarefa cuja recorrência está sendo editada no campo de texto (botão ↻).
  property var repeatTask: null
  property var queue: []

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string glyph: overdueCount > 0 ? "󰄱" : (pending.length > 0 ? "󰄱" : "󰄲")

  implicitWidth: barRow.implicitWidth
  implicitHeight: button.implicitHeight

  function intSetting(name, fallback, lo, hi) {
    var v = parseInt(String(setting(name, fallback)), 10)
    if (isNaN(v)) v = fallback
    return Math.max(lo, Math.min(hi, v))
  }

  // ── Helper calls ───────────────────────────────────────────────────────

  function run(args) {
    queue = queue.concat([args])
    pump()
  }

  function pump() {
    if (actionProc.running || queue.length === 0) return
    var next = queue[0]
    queue = queue.slice(1)
    actionProc.command = ["python3", "-I", root.helperPath].concat(next)
    actionProc.running = true
  }

  function reload() {
    if (listProc.running) { reloadAgain = true; return }
    listProc.running = true
  }
  property bool reloadAgain: false

  function applyList(raw) {
    var s
    try { s = JSON.parse(String(raw || "").trim()) } catch (e) { lastError = "Falha ao ler as tarefas"; return }
    if (!s || !Array.isArray(s.pending)) { lastError = "Falha ao ler as tarefas"; return }
    pending = s.pending.slice(0, 200)
    done = (s.done || []).slice(0, 6)
    overdueCount = Number(s.overdueCount || 0)
    todayCount = Number(s.todayCount || 0)
    syncState = s.sync || null
    allTags = (s.tags || []).slice(0, 30)
    if (filterTag !== "" && allTags.indexOf(filterTag) < 0) filterTag = ""
    lastError = ""
  }

  function tick() {
    if (tickProc.running) return
    tickProc.command = ["python3", "-I", root.helperPath, "tick",
      "--interval", String(nagIntervalMin), "--overdue-interval", String(overdueIntervalMin),
      "--max-snoozes", String(maxSnoozes), "--snooze", String(snoozeMin),
      "--quiet-start", String(quietStart), "--quiet-end", String(quietEnd),
      "--near-hours", String(nearHours), "--keep-remote-days", String(keepRemoteDays)]
    tickProc.running = true
  }

  // Com um filtro ativo, a tarefa nova já entra com aquela tag.
  function withFilterTag(text) {
    if (filterTag === "" || (" " + text.toLowerCase() + " ").indexOf(" #" + filterTag + " ") >= 0) return text
    return text + " #" + filterTag
  }

  function addTask(text) {
    var t = String(text || "").trim()
    if (!t) return
    if (repeatTask) {
      run(["repetir", repeatTask.id, t])
      cancelRepeat()
      return
    }
    run(["add", withFilterTag(t)])
    addField.text = ""
    preview = null
  }

  function startRepeat(task) {
    repeatTask = task
    addField.text = ""
    preview = null
    addField.forceActiveFocus()
  }

  function cancelRepeat() {
    repeatTask = null
    addField.text = ""
    preview = null
  }

  function requestPreview() {
    var t = addField.text.trim()
    if (!t) { preview = null; return }
    previewTimer.restart()
  }

  // ── Formatting ─────────────────────────────────────────────────────────

  function heroMeta() {
    var s
    if (pending.length === 0) s = "Tudo em dia"
    else {
      s = pending.length === 1 ? "1 pendente" : pending.length + " pendentes"
      if (overdueCount > 0) s += " · " + (overdueCount === 1 ? "1 atrasada" : overdueCount + " atrasadas")
    }
    // Só avisa quando a sincronização está falhando; sincronizado é o normal.
    if (syncState && !syncState.ok) s += " · 󰓨 offline"
    return s
  }

  // Na barra: quantas vencem hoje; as atrasadas vêm à parte, em vermelho.
  function barText() {
    return todayCount > 0 ? glyph + " " + todayCount : glyph
  }

  function barTooltip() {
    if (pending.length === 0) return "Tudo em dia"
    var parts = []
    if (overdueCount > 0) parts.push(overdueCount === 1 ? "1 atrasada" : overdueCount + " atrasadas")
    parts.push(todayCount === 0 ? "nada para hoje" : (todayCount === 1 ? "1 para hoje" : todayCount + " para hoje"))
    parts.push(pending.length === 1 ? "1 pendente" : pending.length + " pendentes")
    return parts.join(" · ")
  }

  function priorityText(p) {
    return p === 1 ? "Alta" : (p === 3 ? "Baixa" : "Média")
  }

  function taskMeta(t) {
    var parts = []
    if (t.priority === 1) parts.push("󰈅 Alta")
    else if (t.priority === 3) parts.push("Baixa")
    if (t.dueText) parts.push((t.overdue ? "Atrasada · " : "") + t.dueText)
    if (t.repeatText) parts.push("↻ " + t.repeatText)
    if (t.snoozed) {
      var d = new Date(t.snoozeUntil * 1000)
      parts.push("󰒲 até " + d.toLocaleTimeString(Qt.locale("pt_BR"), "HH:mm"))
    }
    var left = root.maxSnoozes - (t.snoozes || 0)
    if (left <= 0) parts.push("sem adiamentos")
    var tags = (t.tags || []).filter(function(x) { return x !== root.filterTag })
    if (tags.length) parts.push("#" + tags.join(" #"))
    return parts.join("  ·  ")
  }

  function previewText() {
    if (repeatTask) {
      if (!preview) return ""
      if (!preview.ok) return "Não entendi: mensal · toda semana · toda seg, qua · todo dia · nunca"
      return "→ ↻ " + preview.repeatText + (preview.dueText ? "  ·  próxima " + preview.dueText : "")
    }
    if (!preview || !preview.title) return ""
    var s = "→ " + preview.title
    if (preview.dueText) s += "  ·  " + preview.dueText
    if (preview.repeatText) s += "  ·  ↻ " + preview.repeatText
    if (preview.priority !== 2) s += "  ·  " + priorityText(preview.priority)
    if (preview.tags && preview.tags.length) s += "  ·  #" + preview.tags.join(" #")
    return s
  }

  onOpenedChanged: if (opened) {
    repeatTask = null
    reload()
    Qt.callLater(function() { addField.forceActiveFocus() })
  }

  // ── Processes / timers ─────────────────────────────────────────────────

  Process {
    id: listProc
    command: ["python3", "-I", root.helperPath, "list"]
    running: false
    stdout: StdioCollector { id: listOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) root.applyList(listOut.text)
      if (root.reloadAgain) { root.reloadAgain = false; root.reload() }
    }
  }

  Process {
    id: actionProc
    running: false
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { id: actionErr; waitForEnd: true }
    onExited: function(exitCode) {
      root.lastError = exitCode === 0 ? "" : String(actionErr.text || "Falhou").trim().slice(-160)
      root.reload()
      root.pump()
    }
  }

  Process {
    id: tickProc
    running: false
    stdout: StdioCollector { waitForEnd: true }
    onExited: root.reload()
  }

  Process {
    id: previewProc
    running: false
    stdout: StdioCollector { id: previewOut; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0 || addField.text.trim() === "") { root.preview = null; return }
      try { root.preview = JSON.parse(String(previewOut.text).trim()) } catch (e) { root.preview = null }
    }
  }

  Timer {
    id: previewTimer
    interval: 220
    onTriggered: {
      if (previewProc.running) { restart(); return }
      previewProc.command = root.repeatTask
        ? ["python3", "-I", root.helperPath, "repetir-previa", root.repeatTask.id, addField.text.trim()]
        : ["python3", "-I", root.helperPath, "parse", root.withFilterTag(addField.text.trim())]
      previewProc.running = true
    }
  }

  // Cobrança: confere a cada minuto. O primeiro tick espera um pouco depois
  // do login para não disparar junto com o resto da sessão.
  Timer {
    interval: 60 * 1000
    repeat: true
    running: true
    onTriggered: root.tick()
  }
  Timer {
    interval: 20 * 1000
    running: true
    onTriggered: root.tick()
  }

  // Mudanças vindas do terminal ou dos botões da notificação.
  FileView {
    path: root.dataFile
    watchChanges: true
    printErrors: false
    onFileChanged: root.reload()
  }

  Component.onCompleted: reload()

  IpcHandler {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { root.reload(); return "ok" }
    function tick(): string { root.tick(); return "ok" }
  }

  // ── Bar button ─────────────────────────────────────────────────────────

  Row {
    id: barRow
    anchors.fill: parent
    // Encosta o número vermelho no botão, como se fosse o mesmo texto.
    spacing: -Style.spaceReal(8.75)

    WidgetButton {
      id: button
      bar: root.bar
      text: root.barText()
      horizontalMargin: 8.75
      tooltipText: root.opened ? "" : root.barTooltip()
      onPressed: function(buttonCode) {
        if (buttonCode === Qt.MiddleButton) root.tick()
        else root.toggle()
      }
    }

    WidgetButton {
      id: overdueButton
      bar: root.bar
      visible: root.overdueCount > 0
      text: root.overdueCount > 0 ? String(root.overdueCount) : ""
      active: true
      horizontalMargin: 8.75
      tooltipText: root.opened ? "" : root.barTooltip()
      onPressed: function(buttonCode) {
        if (buttonCode === Qt.MiddleButton) root.tick()
        else root.toggle()
      }
    }
  }

  // ── Popup ──────────────────────────────────────────────────────────────

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: addField
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      blocked: addField.activeFocus
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(10)

          PanelHero {
            width: parent.width
            title: "Tarefas"
            meta: root.heroMeta()
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: root.overdueCount > 0 ? "󰀦" : "󰄲"
                color: root.overdueCount > 0 ? root.urgent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
          }

          TextField {
            id: addField
            width: parent.width
            placeholderText: root.repeatTask ? "Repetir “" + root.repeatTask.title + "”: mensal, toda seg, qua, nunca…"
              : root.filterTag !== "" ? "Nova tarefa em #" + root.filterTag + "…" : "Nova tarefa…  ex: Pagar boleto amanhã 10h ! #casa"
            foreground: root.foreground
            font.family: root.fontFamily
            maximumLength: 200
            onTextChanged: root.requestPreview()
            onAccepted: root.addTask(text)
            Keys.onEscapePressed: function(event) {
              if (root.repeatTask) root.cancelRepeat()
              else if (text !== "") text = ""
              else root.close()
              event.accepted = true
            }
            Keys.onTabPressed: function(event) { root.switchPanel(1); event.accepted = true }
          }

          Text {
            textFormat: Text.PlainText
            width: parent.width
            visible: text !== ""
            text: addField.text.trim() !== "" ? root.previewText() : ""
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            elide: Text.ElideRight
          }

          Text {
            textFormat: Text.PlainText
            visible: root.lastError !== ""
            width: parent.width
            text: root.lastError
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          PanelSeparator { foreground: root.foreground }

          // Filtro por tag: clique para mostrar só aquela tag; de novo, tudo.
          Flow {
            width: parent.width
            visible: root.allTags.length > 0
            spacing: Style.space(6)
            Repeater {
              model: root.allTags
              Rectangle {
                required property string modelData
                readonly property bool on: root.filterTag === modelData
                width: chipText.implicitWidth + Style.space(14)
                height: chipText.implicitHeight + Style.space(6)
                radius: height / 2
                color: on ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.22)
                          : (chipMouse.containsMouse ? Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.10) : "transparent")
                border.width: 1
                border.color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, on ? 0.6 : 0.25)
                Text {
                  id: chipText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: "#" + parent.modelData
                  color: parent.on ? root.foreground : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
                MouseArea {
                  id: chipMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.filterTag = parent.on ? "" : parent.modelData
                }
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: root.filterTag !== "" && root.visiblePending.length === 0
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "Nada pendente em #" + root.filterTag
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          Text {
            textFormat: Text.PlainText
            visible: root.pending.length === 0
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            topPadding: Style.space(8)
            bottomPadding: Style.space(8)
            text: "Nada pendente. Aproveite. 🎉"
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
          }

          Column {
            id: pendingColumn
            width: parent.width
            spacing: Style.space(2)
            Repeater {
              model: root.visiblePending
              TaskRow {
                required property var modelData
                width: pendingColumn.width
                task: modelData
              }
            }
          }

          PanelSectionHeader {
            visible: root.done.length > 0
            text: "CONCLUÍDAS"
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Column {
            id: doneColumn
            width: parent.width
            spacing: Style.space(2)
            Repeater {
              model: root.done
              TaskRow {
                required property var modelData
                width: doneColumn.width
                task: modelData
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            width: parent.width
            text: "! alta · !baixa · #tag · hoje · amanhã · sexta · 15/12 · dia 30 · 14h · 9:30 · em 2h · todo dia · toda seg, qua · todo mês dia 5"
            color: Qt.darker(root.foreground, 2.2)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
        }
      }
    }
  }

  // ── Components ─────────────────────────────────────────────────────────

  component TaskRow: CursorSurface {
    id: row
    property var task: ({})
    readonly property bool isDone: !!task.done
    readonly property bool canSnooze: !isDone && (task.snoozes || 0) < root.maxSnoozes
    readonly property color titleColor: isDone ? root.dim : (task.overdue ? root.urgent : root.foreground)

    hasCursor: mouse.containsMouse
    foreground: root.foreground
    implicitHeight: rowContent.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.run([row.isDone ? "undo" : "done", row.task.id])
    }

    RowLayout {
      id: rowContent
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(6)
      spacing: Style.space(10)

      Text {
        textFormat: Text.PlainText
        text: row.isDone ? "󰄵" : (mouse.containsMouse ? "󰄳" : "󰄰")
        color: row.isDone ? root.dim : (row.task.priority === 1 || row.task.overdue ? root.urgent : root.foreground)
        font.family: root.fontFamily
        font.pixelSize: Style.font.icon
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(1)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: row.task.title || ""
          color: row.titleColor
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.strikeout: row.isDone
          elide: Text.ElideRight
        }

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          visible: text !== ""
          text: row.isDone ? "" : root.taskMeta(row.task)
          color: row.task.overdue ? Qt.darker(root.urgent, 1.2) : root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

      PanelActionButton {
        visible: !row.isDone && !!(row.task.url || row.task.localPath)
        iconText: "󰈙"
        tooltipText: "Abrir boleto"
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: root.run(["abrir", row.task.id])
      }

      PanelActionButton {
        visible: row.isDone && !!(row.task.receiptPath || row.task.receiptUrl)
        iconText: "󰈙"
        tooltipText: "Abrir comprovante"
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: root.run(["comprovante", row.task.id])
      }

      PanelActionButton {
        visible: !row.isDone && (!!row.task.barcodeDigits || String(row.task.notes || "").indexOf("Código de barras:") >= 0)
        iconText: "󰆏"
        tooltipText: "Copiar código de barras"
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: root.run(["copiar", row.task.id])
      }

      PanelActionButton {
        visible: !row.isDone
        iconText: "󰑖"
        tooltipText: row.task.repeat ? "Mudar recorrência (↻ " + row.task.repeatText + ")" : "Repetir…"
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: root.startRepeat(row.task)
      }

      PanelActionButton {
        visible: !row.isDone
        iconText: "󰒲"
        tooltipText: row.canSnooze ? "Adiar " + (root.snoozeMin >= 60 ? Math.round(root.snoozeMin / 60) + "h" : root.snoozeMin + " min") : "Sem mais adiamentos"
        foreground: root.foreground
        fontFamily: root.fontFamily
        enabled: row.canSnooze
        opacity: enabled ? 1 : 0.35
        onClicked: root.run(["snooze", row.task.id, String(root.snoozeMin)])
      }

      PanelActionButton {
        iconText: "󰆴"
        tooltipText: "Apagar"
        foreground: root.foreground
        hoverColor: root.urgent
        fontFamily: root.fontFamily
        onClicked: root.run(["delete", row.task.id])
      }
    }
  }
}
