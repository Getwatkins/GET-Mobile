# MD1 UDS Explorer — implementation notes

## Added
- A read-only UDS Explorer reachable from Diagnostics.
- Engine (`0x7E0`/`0x7E8`) and secondary (`0x7E1`/`0x7E9`) address presets. The secondary module is not assumed to be the TCU.
- Single DID reads, a configurable range scanner (up to 1,024 DIDs per run), and repeat polling with a 500 ms pause after each response.
- Per-transaction timestamp, CAN address pair, request bytes, response bytes, outcome, NRC/error detail, and duration.
- Share-sheet export of the complete CSV-style diagnostic report.
- The explorer claims the existing exclusive diagnostic screen ownership so gauge polling does not race its requests; disconnect resets the explorer.

## Protocol behavior
- Only ReadDataByIdentifier (`0x22`) is sent by this screen.
- Positive responses are checked for `0x62` and the requested DID echo.
- Negative responses retain the raw `0x7F 0x22 NRC` bytes; NRC `0x78` is handled by the existing UdsClient wait loop.
- Request timeout is set to 1.5 seconds for scanner efficiency; the response-pending timeout is 10 seconds.
- Default scan range is `F400`–`F4FF`, which includes DIDs observed in the earlier vehicle capture.

## Validation status
- Swift syntax parsing passed for all modified/new Swift files in the local environment.
- A full iOS/Xcode build was not run locally because this environment does not provide Xcode. The repository's existing GitHub Actions macOS workflow is the intended build path.
- No live vehicle test has been performed as part of this code change.
