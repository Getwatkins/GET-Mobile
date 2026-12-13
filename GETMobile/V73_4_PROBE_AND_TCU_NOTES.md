GET Mobile v73.4 - Flash Readiness Probe + Measuring Block Reader

## Flash Readiness Probe (read-only, no key ever sent)
New section on the UDS Explorer screen. Requests a Programming session
(0x10 02), falls back to Extended Diagnostic (0x10 03) if that's refused,
requests a SecurityAccess seed at level 0x11 (the standard VAG SA2
request-seed level - the same constant Flash/UnlockSequence.swift already
uses for Simos18, not a new value), logs everything it gets back including
seed length/bytes, then returns to Default session. Never computes or sends
a key - UnlockSequence's Sa2SeedKeyVm/sa2Script are not touched at all.
This is the one exception to the Explorer's "only sends 0x22" safety note,
and both the note and the probe's own description call that out explicitly.

## Why no transmission (TCU) gauges were added
Reviewed the user's full F400-F4FF scan of the Secondary module (7E1/7E9,
confirmed as the 8HP TCU by last session's successful DTC check). The TCU's
own "PIDs supported" bitmaps (F400, F420, F440) show it answers ONLY generic
legislated OBD PIDs mirrored from the gateway: monitor status (F401, F441),
calc load (F404), coolant temp (F405), RPM (F40C), vehicle speed (F40D),
battery voltage (F442), pedal position (F449). Nothing about gear, ATF
temperature, or torque converter lockup state showed up, or could: SAE
J1979 has no standard PID for any of those. Decoded the bitmaps
programmatically to confirm this rather than eyeballing it - every DID that
answered is accounted for by the bitmap, nothing unexplained.

Real VAG transmission data (ATF temp, selector/driving position, torque
converter lockup, transmission in/out speed) is documented in Ross-Tech's
own public VCDS customer documentation as living in VAG's older "measuring
blocks" scheme - a different UDS service (0x21, ReadDataByLocalIdentifier,
by one-byte group number) than the 0x22 DIDs scanned so far. That's why it
never showed up: wrong service entirely, not a DID range we hadn't tried yet.

## Measuring Block Reader (0x21) - new Explorer section
Added UdsServiceId.readDataByLocalIdentifier (0x21) and
UdsClient.readLocalIdentifier(group:), mirroring the existing DID tools:
read one group, or scan a range (default 1-60, the range Ross-Tech's own
documentation suggests most VAG automatic-transmission measuring blocks
have historically used - a starting point, not a guarantee this specific
ECU uses the same numbering). Bytes are shown raw and hex-only, deliberately
undecoded: there is no verified field layout for any group on this specific
8HP/MG1CS002 combination yet, so nothing was guessed or hardcoded as "byte 0
= ATF temp" the way the F4xx catalog's equations were only written after
being checked against a real capture. Once the user scans this and shares
the results, real transmission gauges/logger channels can be added the same
verified way the engine catalog was - decode only what a real response
confirms, nothing assumed.

Not compiled (no Xcode here) - reviewed by hand; brace/paren/bracket balance
checked on every touched file; Tools/mg1cs002_verify.py re-run (unaffected,
still passes). Run the GitHub Actions build before relying on this.
