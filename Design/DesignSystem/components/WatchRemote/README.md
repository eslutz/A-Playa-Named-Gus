# WatchRemote

The Watch's Remote page. It controls a Jellyfin session playing on another device.

Source: `Sources/Watch/WatchRemoteView.swift`. This preview is a static web rendition. The symbols are hand-drawn stand-ins for the SF Symbols named below.

## Anatomy
- The navigation title is the device's name. Below it are the now-playing title (`headline`), the episode or artist (`footnote`, `secondary-label`), and a position `ProgressView`.
- There are three rows of borderless glyph buttons, `watch-control-gap` (12) apart:
  1. `gobackward.15`, `play.circle.fill` / `pause.circle.fill` (in `title2`), `goforward.15`
  2. `backward.fill`, `speaker.fill` / `speaker.slash.fill`, `forward.fill`
  3. `speaker.minus.fill`, `speaker.plus.fill`, `stop.fill`
- The on-watch audio player (Now Playing) uses one row of previous, play/pause (in `title`) and next, 14 points apart.

## States
- While a command is in flight: an inline `ProgressView("Sending Command")`.
- An error is shown inline in `footnote` with `exclamationmark.triangle`. A finished session shows "Player Gone" with `play.slash`.

## Accessibility
- Every glyph button has a written-out label: "Back 15 seconds", "Play" or "Pause", "Mute" or "Unmute", "Volume up", "Stop".
