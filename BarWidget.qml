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
  // Bounded automatic reconciliation: stop immediate retries on failure, surface
  // the error, and back off until a bounded delay or a new user click.
  property bool applyFailed: false
  property bool pendingStatic: false
  property bool awaitingVerification: false
  property bool expectedPaused: false
  property int reconcileAttempts: 0
  readonly property int maxReconcileAttempts: 3
  property double retryAfterMs: 0

  readonly property bool animated: engineRunning && hasVideo && !manuallyPaused && (!staticWanted || applyFailed)

  // On a vertical bar (left/right dock) the widget's width is the thickness
  // axis: never narrower than the bar itself, so the glyph sits centered in
  // the slot instead of shrinking the bar around it.
  implicitWidth: root.vertical ? Math.max(button.implicitWidth, root.barSize) : button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function tooltip() {
    if (!engineRunning) return strings.t("tooltip.engineDown")
    if (!hasVideo) return strings.t("tooltip.noVideo")
    if (applyFailed) return strings.t("tooltip.applyFailed")
    return animated ? strings.t("tooltip.animated") : strings.t("tooltip.still")
  }

  function clearFailure() {
    applyFailed = false
    reconcileAttempts = 0
    retryAfterMs = 0
  }

  function recordFailure(reason) {
    applyFailed = true
    reconcileAttempts += 1
    var delayMs = Math.min(60000, 15000 * Math.pow(2, reconcileAttempts - 1))
    retryAfterMs = Date.now() + delayMs
    console.warn("nothing.wallpaper-motion: " + reason + " (attempt " + reconcileAttempts + "/" + maxReconcileAttempts + ")")
  }

  function canAutoReconcile() {
    return reconcileAttempts < maxReconcileAttempts && Date.now() >= retryAfterMs
  }

  function refresh() {
    if (busy || poll.running) return
    poll.snapshot = version
    poll.running = true
  }

  // Record the choice and act on it in one process: the flag file first, so a
  // crash before owe answers still leaves the preference behind.
  function setStatic(wantStatic, userInitiated) {
    if (busy || !engineRunning || !hasVideo) return
    if (userInitiated) clearFailure()
    busy = true
    version += 1
    pendingStatic = wantStatic
    awaitingVerification = false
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

    if (awaitingVerification) {
      awaitingVerification = false
      if (hasVideo && manuallyPaused === expectedPaused) {
        clearFailure()
      } else if (hasVideo) {
        recordFailure("engine did not reach requested " + (expectedPaused ? "paused" : "playing") + " state")
      }
      return
    }

    if (!hasVideo || manuallyPaused === flagged) {
      if (applyFailed && hasVideo && manuallyPaused === flagged) clearFailure()
      return
    }

    // A daemon restart drops the manual pause while the flag stays behind, and
    // the same flag can be cleared from the command line instead of the bar.
    if (!canAutoReconcile()) return
    if (flagged && !manuallyPaused) setStatic(true, false)
    else if (justCleared && manuallyPaused) setStatic(false, false)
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
    onExited: function(exitCode) {
      root.busy = false
      if (exitCode !== 0) {
        root.recordFailure("owe " + (root.pendingStatic ? "pause" : "resume") + " exited with code " + exitCode)
        return
      }
      root.awaitingVerification = true
      root.expectedPaused = root.pendingStatic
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
    active: root.applyFailed
    dimmed: !root.engineRunning || !root.hasVideo
    tooltipText: root.tooltip()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) {
        root.setStatic(root.applyFailed ? root.pendingStatic : root.animated, true)
      }
    }
  }
}
