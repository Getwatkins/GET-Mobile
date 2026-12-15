GET Mobile v73.7

## Graph pinch-to-zoom (Views/LogViewerView.swift)
This genuinely wasn't implemented last round - only the table got pinch-zoom,
not the graph (different mechanism: table scales cell size, graph needed to
narrow the chart's X-axis domain). Added: a separate committed+gesture zoom
pair for the graph, a computed `visibleXRange` that narrows chartXScale's
domain around the current scrub point (or the data's center if nothing's
scrubbed yet) as you pinch in, floored at the full data range (can't zoom
out past it) and capped at 40x. Double-tap resets to fully zoomed out.
Zoom resets automatically when the X-axis channel or channel selection
changes, since an old zoom window rarely means anything under new axis
semantics (e.g. an elapsed-seconds window doesn't translate to an RPM
window). A small "Zoomed - double-tap to reset" hint appears only while
actually zoomed in.

## Graph readout clipped in landscape (same file)
Root cause: the graph view had no scroll container at all, unlike the table
(which scrolls itself). In landscape, chart + legend + readout chips could
exceed the viewport height with nowhere to go. Wrapped the whole graph body
in a ScrollView. The chart's own scrub-drag still takes priority for
touches starting on the chart itself (a 1-finger drag and a 2-finger pinch
don't compete for the same touch stream, so the new pinch gesture doesn't
interfere either) - this just gives the rest of the content somewhere to
scroll to when it needs to.

## Gauges top row spacing (Views/GaugesOnlyView.swift)
The expanding Spacer() between Start/Stop and the gauge-style toggle was
pushing them to opposite edges of the screen. Replaced with a tight 14pt
gap between the two controls, flanked by Spacer()s on the OUTSIDE instead -
any leftover width now goes to the margins, and the two controls (which are
used together - start live, then pick a style) sit close together in the
middle.

Not compiled (no Xcode here) - reviewed by hand; brace/paren/bracket balance
checked on every touched file; Tools/mg1cs002_verify.py re-run (unaffected,
still passes). The graph's pinch-zoom math in particular is worth confirming
on-device - chartXScale + a chartOverlay drag together is a combination that
benefits from an actual look, not just a read-through.
