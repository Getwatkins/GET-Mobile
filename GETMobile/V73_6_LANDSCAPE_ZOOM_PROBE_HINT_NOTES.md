GET Mobile v73.6

## Flash probe: NRC 0x22 hint (Model/UdsExplorerSession.swift)
Your retest showed real progress: Programming-from-Extended now gets
conditionsNotCorrect (0x22) instead of the earlier subFunctionNotSupportedInActiveSession
(0x7E) - a different, more specific refusal. 0x22 almost always means an
environmental precondition isn't met, most commonly on automotive ECUs that
the engine must be OFF (ignition on, not running) to enter Programming
session - a standard safety interlock, not something ECU-specific. The probe
now catches this exact NRC (via UdsNegativeResponseException.negativeResponseCode,
not string-matching) and says so in its own log output. Worth retesting with
the engine off if it was running for that attempt.

## Gauges screen: landscape layout (Views/GaugesOnlyView.swift, Views/GaugeSlotCardView.swift)
Root cause: each gauge dial uses aspectRatio(1, .fit) sized by its grid
column's WIDTH with no height limit. Landscape widens each of 2 fixed
columns substantially, which made every dial much TALLER, not smaller - the
opposite of what a short landscape viewport needs, and exactly why the
bottom content was getting clipped.
Fix: `verticalSizeClass == .compact` (the reliable iPhone-landscape signal -
horizontalSizeClass stays .compact in both orientations on most iPhones) now
switches the grid to 3 columns instead of 2 (2 rows of 3 for 6 gauges
instead of 3 rows of 2), and GaugeSlotCardView gained an optional
`compactDialHeight` that explicitly caps each dial's height in landscape via
`.frame(height:)` (nil in portrait = unchanged, today's uncapped behavior).
GaugesOnlyView computes that cap from the actual viewport height (via a
wrapping GeometryReader), budgeting space for the chrome above the grid and
each tile's MIN/MAX + hint row below the dial.
Honest caveat: the budget math is approximate (90/130pt for chrome,
40pt/tile reserved below the dial), and on a genuinely short landscape
viewport the dial height floors at 70pt rather than shrinking further - at
that point a small scroll is the right tradeoff over an illegibly tiny
gauge. This should substantially reduce or eliminate the clipping on most
iPhones; whether it's fully gone on yours specifically is worth confirming,
since the exact numbers weren't tuned against a real device here.

## Saved Logs: pinch-to-zoom on the table (Views/LogViewerView.swift)
Standard accumulating-pinch pattern: `committedZoom` (persists) combined
with `@GestureState gestureZoom` (resets after each pinch ends) via
MagnificationGesture, clamped 0.5x-3x. Column width and cell font size both
scale with it. Double-tap resets to 1x. Scoped to the table only (not the
graph, which has its own X/Y semantics that a generic size-zoom wouldn't
map onto the same way) - table is also what you asked for ("longer logs...
better view"), which is specifically a rows/columns problem.

Not compiled (no Xcode here) - reviewed by hand; brace/paren/bracket balance
checked on every touched file; Tools/mg1cs002_verify.py re-run (unaffected,
still passes). Run the GitHub Actions build before relying on this - the
landscape math in particular is worth confirming on your actual device.
