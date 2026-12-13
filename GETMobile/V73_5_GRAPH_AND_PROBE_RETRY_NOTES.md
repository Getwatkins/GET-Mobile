GET Mobile v73.5

## Flash probe refinement (Model/UdsExplorerSession.swift)
Your probe log showed: Programming-from-Default refused (0x7E), Extended
accepted, SecurityAccess level 0x11 refused as subFunctionNotSupported (0x12)
from within Extended session. The probe now also retries entering
Programming session FROM Extended (the standard VAG sequence many ECUs
require: Default -> Extended -> Programming, not Default -> Programming
directly) before giving up, and if that succeeds, retries SecurityAccess
level 0x11 from there too, since plenty of real ECUs only expose a
programming-related security level once actually inside Programming session,
not from Extended. Still no key ever computed or sent - this is session
sequencing, not security probing. If 0x11 is still rejected after that, the
probe stops and reports it rather than trying other level numbers - cycling
through arbitrary SecurityAccess levels starts to look like searching for a
way past security rather than correct protocol usage, which isn't something
to automate.

## Saved Logs: graphical viewer (Views/LogViewerView.swift)
Ported the exact scrub-to-inspect chart pattern DidLoggerView already uses
for LIVE logging into the SAVED log viewer, then extended it per your ask:
- Multi-channel: up to 4 channels at once (a "Channels" sheet, ordered
  selection so each keeps a stable color). With one channel selected the
  chart shows its real value scale; with more than one, each is
  independently min-max normalized to 0-1 for shape comparison (units like
  RPM and AFR don't share a scale) - called out in a small note so it's
  not mistaken for literal values.
- Tap/drag to inspect: same RuleMark + nearest-point lookup as the live
  chart, now reading from the parsed CSV instead of a live sample buffer.
  The readout below the chart always shows REAL values for every selected
  channel at that point, regardless of the 0-1 normalization used for the
  chart's Y position - that's what answers "what was this reading."
- X-axis selector: "Time" (the CSV's own Elapsed (s) column) or any other
  channel, same as DataZap's own X-axis picker - e.g. plot AFR against RPM
  instead of against time. Because a non-time axis isn't necessarily
  monotonic, the nearest-point search is a straightforward linear scan
  rather than assuming sorted order.
- Table mode (from the previous patch) is unchanged and still the default;
  a segmented control switches between Table and Graph.

Not compiled (no Xcode here) - reviewed by hand; brace/paren/bracket balance
checked; Tools/mg1cs002_verify.py re-run (unaffected, still passes). Run the
GitHub Actions build before relying on this.
