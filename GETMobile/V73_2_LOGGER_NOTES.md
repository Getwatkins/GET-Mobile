GET Mobile v73.2 - Standard Logger: shorter per-channel timeout + debounced error

From the user's 2026-12-02 21:59 session (40-column CSV, all MG1CS002 catalog
channels selected):

- Baseline row time: 2.4-2.8s for ~39 channels (~78ms/channel average). This
  is expected - each channel is its own full UDS round trip over the GVRET
  WiFi bridge - and is NOT something this patch changes. Fewer selected
  channels is the only way to meaningfully speed up a row; a multi-DID
  combined-request approach was considered but needs ECU-side testing before
  it's worth building (MG1CS002 may or may not accept multiple DIDs in a
  single 0x22 request) - flagged as a possible future experiment, not done here.
- 2 of 14 rows took ~5.5-5.7s instead of ~2.7s, each with exactly one blank
  cell (Charge Air Temp, Fuel Rail Press - both multi-frame DIDs). This is
  DidLoggerSession hitting its existing 3.0s per-request timeout on a single
  dropped frame - the Logger's own version of the live-gauge issue fixed in
  v73.1, just not patched there yet.

Fix (DidLoggerSession.swift only):
- Each channel read inside the logging loop now uses a 1.0s timeout (via the
  readDataByIdentifier(_:timeoutSeconds:) overload added in v73.1), instead of
  the connection's 3.0s. Measured round trips stay well under 150ms even for
  multi-frame DIDs, so this is a comfortable margin while cutting the cost of
  a miss from 3.0s to 1.0s.
- A missed channel only raises `lastError` after 2 consecutive misses on that
  SAME channel, not the first one - matching GaugeSlot's debounce. The CSV
  behavior is unchanged: a missed channel still leaves that one cell blank
  for that row (correct - the data genuinely wasn't read that cycle) and the
  row still completes.

Not changed: attach()'s own requestTimeoutSeconds = 3 (that's the connection-
level default state that reconnect/setup logic may rely on elsewhere), and
nothing about the 40-channel catalog or export format.

Not compiled (no Xcode here) - reviewed by hand; brace/paren balance checked;
Tools/mg1cs002_verify.py re-run (unaffected, still passes). Run the GitHub
Actions build before relying on this.
