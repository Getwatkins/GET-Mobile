# V73.9 — Flash Readiness Probe: baseline readings + per-step timing

## What changed
`UdsExplorerSession.probeFlashReadiness` now logs, before touching any
diagnostic session:

- **Battery Voltage**, read from whichever catalog is active
  (`EcuFamily.current.catalog`) - works for both Simos18 (0x14A6) and
  MG1CS002 (0xF442), decoded through the same `DidValueDecoder` the
  gauges/logger already use, so the number matches what the gauge screen
  would show.
- **Gear/PRNDL**, same approach, but MG1CS002's catalog has no verified
  DID for it (the TCU F4xx scan turned out to be OBD-mirrored PIDs only -
  nothing covers gear position). Rather than guess at an unverified DID
  to fill that in, the probe logs that plainly and asks you to note gear
  position by hand for that run if it matters. On Simos18, where a Gear
  DID (0x210F) is in the catalog, it reads normally.

Every session-change and the SecurityAccess seed request now also log
how long they took (`timedCall` wraps each one), e.g.
`Rejected after 340 ms: ...` instead of just `Rejected: ...`.

The point: "key-on/engine-off gave the same result" was a dead end as a
single data point. With voltage + gear (where available) + step timing
on every run, two runs that both say `conditionsNotCorrect` can actually
be compared against each other instead of just repeated.

## Not touched
No new UDS requests beyond the existing two reads (Battery Voltage,
Gear) - both already-verified, already-used-elsewhere DIDs, read the
same read-only way the gauges do. Nothing about session sequencing,
the SecurityAccess level tried (still 0x11, still seed-only, still no
key), or what the probe does on Simos18 vs MG1CS002 changed.

## Testing
Not compiled here. Please run it on both families if you can - the
"no verified DID" path for MG1CS002's Gear line only gets exercised
there, not on Simos18.
