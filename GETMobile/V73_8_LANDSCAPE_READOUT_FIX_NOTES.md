# V73.8 — Landscape log graph: readout no longer needs a scroll

## The bug
V73.6 wrapped the graph tab in a vertical `ScrollView` so the readout chips
had *somewhere* to go in landscape instead of being clipped outright. That
stopped the clipping, but on an actual landscape phone screen the stacked
layout (controls → caption → 220pt chart → zoom hint → readout grid) is
still taller than the screen, so the values end up below the fold and you
have to scroll down to read them — exactly what the screenshot shows.

## The fix
`LogViewerView.graph` now branches on `@Environment(\.verticalSizeClass)`
(`.compact` on an iPhone means short-vertically, i.e. landscape):

- **Portrait (`portraitGraph`)** — unchanged. Same stacked layout, same
  220pt fixed chart height, same `readout` grid below it, still in a
  `ScrollView` as a safety net.
- **Landscape (`landscapeGraph`)** — chart on the left, a 150pt-wide
  column on the right with a compact vertical legend + compact readout
  rows. No outer `ScrollView`; the chart uses `maxHeight: .infinity` so it
  fills whatever vertical space is actually available instead of a fixed
  220pt, and the whole `HStack` is sized to the container rather than
  letting content dictate a height taller than the screen. The chart's
  built-in top legend is hidden in this mode (it ate vertical space the
  short screen doesn't have) in favor of the side column's own legend.

The Chart view itself (marks, scrub drag, pinch zoom, scale) is now built
once in `chartView(showLegend:flexibleHeight:)` and shared by both
layouts, so portrait and landscape can't drift apart on gesture behavior —
only legend visibility and height strategy differ between them.

A `ScrollView` remains around the landscape side column as a safety net
(smallest phone + largest Dynamic Type could still be tight with 4
channels selected), but in the normal case nothing needs to scroll to be
seen.

## Not touched
Table tab, pinch-to-zoom on either tab, X-axis picker, channel picker,
CSV parsing/loading. Portrait graph layout is byte-for-byte the same
behavior as before, just refactored into `portraitGraph` +
`graphControls` + `chartView` instead of one long inline body.

## Testing
Not compiled here (no Xcode in this environment) — reviewed by hand
against the SwiftUI/Charts APIs used elsewhere in this file. Please build
and check both orientations on the actual phone, especially with the
full 4 channels selected and the scrub readout open, before taking this
as done.
