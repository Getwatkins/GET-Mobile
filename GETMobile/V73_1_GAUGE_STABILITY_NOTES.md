GET Mobile v73.1 - live gauge stability fix (follow-up to the MG1CS002 patch)

Symptom reported: on the GVRET/Macchina A0 WiFi bridge, gauges would sometimes
freeze briefly and a red communication error would flash at the bottom of the
Gauges screen. The debug log supplied for this was clean (no NRC, no timeout) -
it didn't happen to capture the failure moment - so this fix comes from reading
the polling code itself, not from a captured failure.

Root cause (pre-existing, not introduced by the MG1CS002 patch - MG1CS002 just
polls more DIDs per cycle than Simos18's old default, making it more likely to
hit): GaugeSessionViewModel.pollAllSlots() awaits each gauge's DID read
sequentially, each with UdsClient's normal 5-second timeout. A WiFi-bridge
transport (GVRET on a Macchina A0) drops the occasional CAN frame under normal
operation - GvretWifiManager's own doc comments already describe this class of
problem on the HSL path. When that happens to one gauge's request, that single
dropped frame:
  1. Blocks every gauge *after* it in that same poll cycle for up to the full 5s
     (sequential await, not parallel) - this is the "delay."
  2. Immediately blanks that gauge to "--" and raises the red banner on the very
     first miss, with no retry or debounce - this is the "red error."

Fix (GaugeSession.swift + UdsClient.swift, live gauge polling only):
- UdsClient gained a `readDataByIdentifier(_:timeoutSeconds:)` overload that
  temporarily swaps the per-request timeout instead of a global change. Live
  gauge polling now uses 1.5s instead of 5s - comfortably above every round
  trip seen in testing (consistently well under 150ms, multi-frame reads
  included) on both BLE and the GVRET bridge, while cutting the worst-case
  stall from 5s to 1.5s per dropped frame.
- GaugeSlot now absorbs a single isolated miss: it only blanks itself and
  reports up to the session's red banner after 2 consecutive failures
  (~roughly half a second of real signal loss), not the first one. A lone
  dropped frame now just... doesn't show, and the next poll cycle (~250ms+
  request time later) quietly produces a good value.

Deliberately NOT changed: Standard Logger, UDS Explorer, Diagnostics and
anything using UdsClient's default requestTimeoutSeconds (still 5s) or
responsePendingTimeoutSeconds (still 30s, for NRC 0x78 during
session/security/flash operations) - those value a correct read, or already
have no comparable "every slot after this one waits" stall (Logger's own
pollLoop doc comment notes it has none of HSL's multi-frame burst problem).

Still open: if the red error keeps appearing even after this (i.e. losing 2+
frames in a row repeatedly, not just one), that points at something more
sustained - e.g. the GVRET TCP connection actually dropping and the 1.0s
auto-reconnect + ~0.5s GVRET re-setup handshake running (GvretWifiManager's
scheduleReconnectIfNeeded/setup()). If it recurs, grab the GVRET Debug Log
screen (not just this UDS-level log) spanning the moment it happens - it will
show a "GVRET disconnected - attempting automatic reconnect..." line if that's
what's going on, which would need a separate fix (e.g. surfacing reconnect
state in the gauge UI instead of a generic error).

Not compiled (no Xcode here) - reviewed by hand; brace/paren balance checked.
Run the GitHub Actions build before relying on this.
