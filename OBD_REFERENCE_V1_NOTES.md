# Generic OBD-II Reference / UDS Cross-Reference

Added to GET Mobile as a read-only diagnostics screen.

## Behavior
- SAE J1979 Mode 01 requests use functional CAN request ID `0x7DF`.
- Responses are filtered to engine ECU response ID `0x7E8`.
- Supports common reference PIDs: calculated load (04), coolant temperature (05), intake manifold pressure (0B), RPM (0C), vehicle speed (0D), intake-air temperature (0F), MAF (10), throttle (11), fuel level (2F), and control-module voltage (42).
- Offers single reads, repeated monitoring, one-pass polling of the PID list, and CSV-style report export.
- Synchronized cross-reference mode reads one selected Mode 01 PID followed by one selected UDS DID (default `F40C`) and records timestamped raw responses, decoded standard value, and duration.
- ELM327 Wi-Fi and BLE parsing recognizes Mode 01 positive responses (`41 <PID>`) while retaining the existing UDS parser path.
- Uses the existing `UdsTransport` interface, so the same requests can be sent through supported GVRET / ESP32 ISO-TP transports.

## Safety / limitations
- All newly added requests are read-only: Mode 01 service `0x01` and UDS ReadDataByIdentifier `0x22` only.
- No diagnostic session changes, security access, DTC clearing, or programming operations are added.
- PID availability depends on the ECU and emissions-market calibration. An unsupported PID is recorded as no response/unexpected response, not assigned a fabricated value.
- The cross-reference capture is sequential (OBD PID, then UDS DID), not simultaneous. Its timestamp and duration are retained to correlate values under stable operating conditions.
- This archive was syntax-parsed with Swift 6.2.1 on Linux. An Xcode/iOS build was not run in this environment; validate via the project's GitHub Actions workflow.
