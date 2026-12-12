GET Mobile v73.3 - logging speed, gauge layout, saved-log viewer

From the user's 2026-12-04 log (TCU DTC check on 0x7E1/0x7E9 succeeded too -
the 8HP's address, previously unconfirmed in EcuFamily, now has a real
positive response behind it).

## 1. Standard Logger speed (Model/DidLoggerSession.swift, UDS/UdsClient.swift, Model/Mg1Cs002DidCatalog.swift)
Two independent, additive changes, both safe:
- Dedup: a row now requests each UNIQUE DID once, not once per selected
  gauge/column. Selecting both AFR and Lambda (same DID F434), or Boost and
  MAP (same DID F487), used to send that DID's request twice a row for
  nothing. Applies to both families.
- Combined reads (MG1CS002 only): ISO 14229-1 allows asking for several DIDs
  in one ReadDataByIdentifier request. DidLoggerSession now probes this once
  at the start of a session - if the ECU answers cleanly, every row becomes
  ONE request instead of N for the rest of that session; if the ECU rejects
  it (negative response) or the response doesn't parse the way our length
  table says it should, it falls back permanently to the existing per-DID
  loop for that session, so there's nothing to lose by trying. Gated to
  MG1CS002 specifically because parsing a combined response requires already
  knowing each DID's full raw length (not just the trimmed value each gauge
  decodes) - Mg1Cs002DidCatalog.rawResponseLength supplies that, taken
  directly from the verified 2026-11-22 capture and cross-checked by script
  against it (36/36 DIDs match exactly, no transcription errors).
  Simos18 has no such table, so it always uses the per-DID path, unchanged.
Not changed: the per-DID path's own 1.0s timeout / 2-miss debounce from
v73.2 - still there, now just applied per unique DID (or to the whole
combined row) instead of per selected channel.

## 2. Gauges screen layout (Views/GaugeSlotCardView.swift, Views/GaugesOnlyView.swift)
- MIN/MAX text: 11pt -> 14pt, minimumScaleFactor 0.65 -> 0.8 (won't shrink
  as aggressively on a long value).
- Start/Stop Live moved off its own big centered row and into the same row
  as the Gauge style toggle (smaller padding, left-aligned next to the
  toggle on the right). Removes roughly a full row of vertical space, which
  is what was pushing the bottom two gauges' MIN/MAX off-screen without a
  scroll on a phone-sized viewport.

## 3. Saved Logs viewer (new Views/LogViewerView.swift, Views/HomeRoute.swift,
   Views/ContentView.swift, Views/LoggingMenuView.swift)
- New "View Saved Logs" tile on the Logging screen (reuses the IconLog
  asset - no new icon was added, since inventing an asset name that doesn't
  exist in the catalog would just show a blank image at runtime). Works
  fully offline - no ECU connection required, unlike every other Logging
  tile.
- List screen: every saved CSV, newest first, with date/size, swipe-to-
  delete, EditButton for multi-delete.
- Detail screen: the CSV rendered as a scrollable table (horizontal AND
  vertical scroll - LazyVStack for rows so it stays responsive on a long
  log), plus row/channel-count summary, Share (reuses ShareLink, same as
  the existing Export button), and Delete.
- DidLoggerSession.exportCSV() now writes into the Documents directory
  instead of FileManager's temporaryDirectory. temporaryDirectory is exactly
  what its name says - the OS can purge it at any time with no warning,
  which was fine when a CSV only needed to survive one immediate ShareLink
  tap, but doesn't survive long enough to show up later in a saved-logs
  list. This is the one behavior change outside the three asks: without it,
  there would be nothing durable for the new viewer to find.
- Deliberately NOT changed: CSVs still only get saved when the person taps
  "Export CSV" in the Standard Logger, same as before - no auto-save-on-stop
  was added, since that wasn't asked for and would create files for every
  accidental Start/Stop tap. Worth knowing: a session has to be exported at
  least once to show up in the new viewer.

Not compiled (no Xcode here) - reviewed by hand; brace/paren/bracket balance
checked on every touched file; Tools/mg1cs002_verify.py re-run (unaffected,
still passes, including a fresh check that Mg1Cs002DidCatalog's new
rawResponseLength table matches the verified capture exactly). Run the
GitHub Actions build before relying on this.
