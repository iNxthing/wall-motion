import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A theme's still wallpaper can ship a loop video beside it, which Omarchy's
// wallpaper engine (owe) plays over the still. On a machine without hardware
// video decode that loop costs most of a core, so this widget holds the
// current frame with `owe pause` and resumes it on the way back.
//
// The choice lives in a flag file under the toggles directory, so a login or a
// daemon restart re-applies it instead of quietly animating again. That also
// gives the same switch a command line: `omarchy toggle static-wallpaper on`.
BarWidget {
  id: root
  moduleName: "nothing.wallpaper-motion"

  readonly property string home: Quickshell.env("HOME")
  readonly property string flagPath: home + "/.local/state/omarchy/toggles/static-wallpaper"

  // owe answered, so the widget has something to control.
  property bool engineRunning: false
  // The background is a video rather than a plain still.
  property bool hasVideo: false
  // The flag file exists: the user asked for a still wallpaper.
  property bool staticWanted: false
  // What the previous poll saw, so a flag removed from outside the widget
  // resumes playback instead of leaving the frame held forever.
  property bool lastFlagged: false
  // owe is paused by `owe pause` rather than by the fullscreen or battery policy.
  property bool manuallyPaused: false
  property bool busy: false
  // Bumped on every local change, so a poll that started before it cannot
  // report the state that change replaced.
  property int version: 0

  readonly property bool animated: engineRunning && hasVideo && !staticWanted && !manuallyPaused

  // On a vertical bar (left/right dock) the widget's width is the thickness
  // axis: never narrower than the bar itself, so the glyph sits centered in
  // the slot instead of shrinking the bar around it.
  implicitWidth: root.vertical ? Math.max(button.implicitWidth, root.barSize) : button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function tooltip() {
    if (!engineRunning) return strings.t("tooltip.engineDown")
    if (!hasVideo) return strings.t("tooltip.noVideo")
    return animated ? strings.t("tooltip.animated") : strings.t("tooltip.still")
  }

  function refresh() {
    if (busy || poll.running) return
    poll.snapshot = version
    poll.running = true
  }

  // Record the choice and act on it in one process: the flag file first, so a
  // crash before owe answers still leaves the preference behind.
  function setStatic(wantStatic) {
    if (busy || !engineRunning || !hasVideo) return
    busy = true
    version += 1
    staticWanted = wantStatic
    lastFlagged = wantStatic
    applyProc.command = [
      "bash", "-c",
      'if [[ $2 == 1 ]]; then mkdir -p "${1%/*}" && : > "$1"; else rm -f "$1"; fi; exec owe "$3"',
      "_", flagPath, wantStatic ? "1" : "0", wantStatic ? "pause" : "resume"
    ]
    applyProc.running = true
  }

  function consume(text) {
    var lines = String(text || "").split("\n").filter(function(line) { return line.trim() !== "" })
    // owe's status first, then the flag: both are read after whatever the user
    // just did, so a stale pair cannot look like drift.
    var flagged = String(lines.length > 0 ? lines[lines.length - 1] : "").trim() === "static"
    var status = ({})
    try {
      status = JSON.parse(lines.slice(0, Math.max(0, lines.length - 1)).join("\n") || "{}")
    } catch (e) {
      status = ({})
    }

    var ok = status.status === "ok"
    var justCleared = lastFlagged && !flagged

    engineRunning = ok
    hasVideo = ok && status.source_kind === "video"
    staticWanted = flagged
    manuallyPaused = ok && status.manual_pause === true
    lastFlagged = flagged

    // A daemon restart drops the manual pause while the flag stays behind, and
    // the same flag can be cleared from the command line instead of the bar.
    if (hasVideo && flagged && !manuallyPaused) setStatic(true)
    else if (hasVideo && justCleared && manuallyPaused) setStatic(false)
  }

  Process {
    id: poll
    // The version this poll reads for; a poll from before a click is dropped.
    property int snapshot: 0
    command: [
      "bash", "-c",
      'owe status 2>/dev/null || true; if [[ -f "$1" ]]; then echo static; else echo animated; fi',
      "_", root.flagPath
    ]
    stdout: StdioCollector { id: pollOut }
    onExited: function() {
      if (snapshot === root.version) root.consume(pollOut.text)
    }
  }

  Process {
    id: applyProc
    onExited: function() {
      root.busy = false
      root.refresh()
    }
  }

  Timer {
    interval: 5000
    repeat: true
    // Keeps polling even while owe is down, so the widget comes back to life
    // when the engine does.
    running: root.visible
    onTriggered: root.refresh()
  }

  Component.onCompleted: refresh()

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.animated ? "\u{F05D8}" : "\u{F02E9}"
    dimmed: !root.engineRunning || !root.hasVideo
    tooltipText: root.tooltip()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.setStatic(root.animated)
    }
  }
}
