GET Mobile v73 - ECU families, first new family: Bosch MG1CS002 (Audi 3.0T 2021-23)

Target: ECU 80A-907-559-N, 8HP TCU 80A-927-156-N.

What changed
- New `EcuFamily` (Simos18, MG1CS002), persisted in UserDefaults. `CommonDidCatalog.all`
  now returns the active family's catalog, so gauges, Standard Logger, Performance
  (Vehicle Speed) and the picker all follow it.
- New `Mg1Cs002DidCatalog`: 40 channels built from the F4xx DIDs that answered in the
  UDS Explorer scan (7E0/7E8, F400-F4FF: 53 positive / 203 NRC 0x31).
- `CommonDidEntry.byteOffset` (default 0, Simos unchanged) + `DidValueDecoder` support, because
  PIDs 0x67/0x68/0x6D/0x70/0x77/0x87 start with a "supported" bit-field byte.
- Home screen: ECU family menu. `GaugeSessionViewModel.selectFamily` stops live polling and rebuilds
  the six gauges from that family's defaults. DidLoggerSession drops channel names that don't exist
  in the new family.
- Flash ECU tile, HSL Datalogger tile and CarPlay HSL start are disabled for MG1CS002.
  They are Simos18-specific (CBOOT/block layout/SA2 scripts, patched-ASW 0x3E handler).

How the DIDs were decoded
F4xx on this ECU == SAE J1979 Mode 01 PID xx (F40C = RPM). The six "PIDs supported" bitmaps the
ECU returned list exactly the 53 DIDs that answered. Run `python3 Tools/mg1cs002_verify.py`
to decode the capture with the shipping Swift equations and re-check the bitmaps.

ECU-specific quirks seen in the capture (idle, warm, stationary)
- PID 0B (MAP), 10 (MAF), 0F (IAT), 5C (oil temp) are NOT supported. Substitutes used:
  MAP/boost <- PID 87, IAT <- PID 68 sensor 1. There is no oil temperature gauge.
- Pedal Pos (PID 49) is the absolute sensor and reads ~15% at rest.
- Torque (Nm) = (PID 62 percent) x 5, assuming the 500 Nm reference that PID 63 reported.
- Boost/Vacuum uses a fixed 14.696 psi atmosphere; at altitude it reads a bit low under boost.

NOT verified / known gaps
- Only idle values exist in the capture. Boost behaviour under load (PID 87 vs PID 70) must be
  confirmed with a log taken during a pull.
- PID A4 (transmission gear) payload layout is not decoded; the 8HP TCU is not scanned yet.
- Manufacturer-specific DIDs (anything outside F4xx) are unknown. None were invented.
- Not compiled: no Xcode here. Syntax reviewed by hand; run the GitHub Actions build.
