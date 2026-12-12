import Foundation

/// Gauge/logger catalog for the 2021-2023 Audi 3.0T Bosch MG1CS002
/// (ECU 80A-907-559-N).
///
/// SOURCE OF TRUTH: a UDS Explorer scan of DIDs F400-F4FF on 7E0/7E8
/// (256 requests, 53 positive). On this ECU the F4xx DIDs mirror SAE J1979
/// Mode 01 PIDs one-for-one: DID F4xx == PID 0xxx (F40C = PID 0C = RPM).
/// Every scaling below is the J1979 formula for that PID, and the PID
/// supported-bitmaps the ECU returned (F400/F420/F440/F460/F480/F4A0) match
/// the 53 positive DIDs exactly - see Tools/mg1cs002_verify.py.
///
/// Multi-field PIDs (0x68, 0x6D, 0x70, 0x77, 0x87, 0x67) begin with a
/// "supported" bit-field byte, so the value of interest is read from
/// `byteOffset` instead of byte 0.
///
/// NOT covered here: the ECU's manufacturer-specific DIDs (anything outside
/// F4xx). Those need to be found with further scans; do not guess them.
enum Mg1Cs002DidCatalog {
    /// Full raw response length (bytes after the echoed 2-byte DID) for
    /// every DID this catalog reads - NOT the same as a CommonDidEntry's own
    /// `length`, which is only the slice of that response a given gauge
    /// decodes (see `byteOffset`). Needed to split a combined multi-DID
    /// ReadDataByIdentifier response back into per-DID chunks, since ISO
    /// 14229-1 doesn't self-describe each block's length in that response -
    /// the caller has to already know it. Taken directly from the verified
    /// 2026-11-22 capture (Tools/mg1cs002_verify.py's CAPTURE dict); every
    /// DID this catalog uses is present there, so this table is complete for
    /// this family, not a guess for DIDs we haven't actually seen.
    static let rawResponseLength: [UInt16: Int] = [
        0xF404: 1, 0xF405: 1, 0xF406: 1, 0xF407: 1, 0xF40C: 2, 0xF40D: 1,
        0xF40E: 1, 0xF411: 1, 0xF415: 2, 0xF41F: 2, 0xF42E: 1, 0xF42F: 1,
        0xF431: 2, 0xF433: 1, 0xF434: 4, 0xF43C: 2, 0xF442: 2, 0xF443: 2,
        0xF444: 2, 0xF445: 1, 0xF446: 1, 0xF449: 1, 0xF44C: 1, 0xF456: 1,
        0xF462: 1, 0xF463: 2, 0xF467: 3, 0xF468: 7, 0xF46D: 11, 0xF470: 10,
        0xF477: 5, 0xF487: 5, 0xF48E: 1, 0xF49D: 4, 0xF49E: 2, 0xF4A6: 4,
    ]

    static let all: [CommonDidEntry] = {
        entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()

    private static let entries: [CommonDidEntry] = [
        // --- Engine / load -------------------------------------------------
        CommonDidEntry(name: "Engine Speed",    unit: "rpm",   equation: "x / 4",            did: 0xF40C, length: 2, signed: false, progMin: 0,    progMax: 7000),
        CommonDidEntry(name: "Vehicle Speed",   unit: "km/hr", equation: "x",                did: 0xF40D, length: 1, signed: false, progMin: 0,    progMax: 250),
        CommonDidEntry(name: "Calc Load",       unit: "%",     equation: "x / 2.55",         did: 0xF404, length: 1, signed: false, progMin: 0,    progMax: 100),
        CommonDidEntry(name: "Abs Load",        unit: "%",     equation: "x / 2.55",         did: 0xF443, length: 2, signed: false, progMin: 0,    progMax: 200),
        CommonDidEntry(name: "Timing Adv",      unit: "°",     equation: "x / 2 - 64",       did: 0xF40E, length: 1, signed: false, progMin: -10,  progMax: 50),
        CommonDidEntry(name: "Run Time",        unit: "s",     equation: "x",                did: 0xF41F, length: 2, signed: false, progMin: 0,    progMax: 3600),

        // --- Throttle / pedal ----------------------------------------------
        CommonDidEntry(name: "TPS",             unit: "%",     equation: "x / 2.55",         did: 0xF411, length: 1, signed: false, progMin: 0,    progMax: 100),
        CommonDidEntry(name: "TPS Rel",         unit: "%",     equation: "x / 2.55",         did: 0xF445, length: 1, signed: false, progMin: 0,    progMax: 100),
        CommonDidEntry(name: "TPS Cmd",         unit: "%",     equation: "x / 2.55",         did: 0xF44C, length: 1, signed: false, progMin: 0,    progMax: 100),
        // PID 49 is the *absolute* pedal sensor: it reads ~15% at rest (observed 14.9%), not 0%.
        CommonDidEntry(name: "Pedal Pos",       unit: "%",     equation: "x / 2.55",         did: 0xF449, length: 1, signed: false, progMin: 0,    progMax: 100),

        // --- Temperatures ---------------------------------------------------
        CommonDidEntry(name: "Coolant Temp",    unit: "°C",    equation: "x - 40",           did: 0xF405, length: 1, signed: false, progMin: -40,  progMax: 130),
        CommonDidEntry(name: "Coolant Temp 2",  unit: "°C",    equation: "x - 40",           did: 0xF467, length: 1, signed: false, progMin: -40,  progMax: 130, byteOffset: 2),
        // PID 0F (IAT) is NOT supported (NRC 0x31); PID 68 sensor 1 is.
        CommonDidEntry(name: "IAT",             unit: "°C",    equation: "x - 40",           did: 0xF468, length: 1, signed: false, progMin: -40,  progMax: 80,  byteOffset: 1),
        CommonDidEntry(name: "Charge Air Temp", unit: "°C",    equation: "x - 40",           did: 0xF477, length: 1, signed: false, progMin: -40,  progMax: 80,  byteOffset: 1),
        CommonDidEntry(name: "Ambient Temp",    unit: "°C",    equation: "x - 40",           did: 0xF446, length: 1, signed: false, progMin: -40,  progMax: 50),
        CommonDidEntry(name: "Cat Temp B1S1",   unit: "°C",    equation: "x / 10 - 40",      did: 0xF43C, length: 2, signed: false, progMin: 0,    progMax: 1000),

        // --- Pressures ------------------------------------------------------
        // PID 0B (MAP) is NOT supported; PID 87 (intake manifold abs. pressure) is.
        CommonDidEntry(name: "MAP",             unit: "kpa",   equation: "x * 0.03125",      did: 0xF487, length: 2, signed: false, progMin: 0,    progMax: 300, byteOffset: 1),
        CommonDidEntry(name: "Boost/Vacuum",    unit: "psi",   equation: "((x * 0.03125) * 0.1450377) - 14.696", did: 0xF487, length: 2, signed: false, progMin: -14, progMax: 30, byteOffset: 1),
        // PID 70 "actual boost pressure A" (pre-throttle charge pressure). Read ~ambient at idle.
        CommonDidEntry(name: "Charge Pressure", unit: "kpa",   equation: "x * 0.03125",      did: 0xF470, length: 2, signed: false, progMin: 0,    progMax: 400, byteOffset: 3),
        CommonDidEntry(name: "Baro",            unit: "kpa",   equation: "x",                did: 0xF433, length: 1, signed: false, progMin: 50,   progMax: 110),
        // PID 6D "actual rail pressure A", 10 kPa/bit -> bar = raw / 10.
        CommonDidEntry(name: "Fuel Rail Press", unit: "bar",   equation: "x / 10",           did: 0xF46D, length: 2, signed: false, progMin: 0,    progMax: 250, byteOffset: 3),

        // --- Fueling / lambda -----------------------------------------------
        // PID 34: wideband B1S1, first two bytes = equivalence ratio (lambda) * 32768.
        CommonDidEntry(name: "Lambda",          unit: "l",     equation: "x / 32768",        did: 0xF434, length: 2, signed: false, progMin: 0,    progMax: 2),
        CommonDidEntry(name: "AFR",             unit: ":1",    equation: "(x / 32768) * 14.7", did: 0xF434, length: 2, signed: false, progMin: 10, progMax: 20),
        CommonDidEntry(name: "Lambda SP",       unit: "l",     equation: "x / 32768",        did: 0xF444, length: 2, signed: false, progMin: 0,    progMax: 2),
        CommonDidEntry(name: "STFT",            unit: "%",     equation: "x / 1.28 - 100",   did: 0xF406, length: 1, signed: false, progMin: -25,  progMax: 25),
        CommonDidEntry(name: "LTFT",            unit: "%",     equation: "x / 1.28 - 100",   did: 0xF407, length: 1, signed: false, progMin: -25,  progMax: 25),
        CommonDidEntry(name: "LTFT Sec B1",     unit: "%",     equation: "x / 1.28 - 100",   did: 0xF456, length: 1, signed: false, progMin: -25,  progMax: 25),
        CommonDidEntry(name: "O2 B1S2",         unit: "V",     equation: "x / 200",          did: 0xF415, length: 1, signed: false, progMin: 0,    progMax: 1.1),
        CommonDidEntry(name: "Fuel Rate",       unit: "g/s",   equation: "x * 0.05",         did: 0xF49D, length: 2, signed: false, progMin: 0,    progMax: 60),
        CommonDidEntry(name: "Exhaust Flow",    unit: "kg/hr", equation: "x * 0.2",          did: 0xF49E, length: 2, signed: false, progMin: 0,    progMax: 2000),
        CommonDidEntry(name: "Purge Duty",      unit: "%",     equation: "x / 2.55",         did: 0xF42E, length: 1, signed: false, progMin: 0,    progMax: 100),
        CommonDidEntry(name: "Fuel Level",      unit: "%",     equation: "x / 2.55",         did: 0xF42F, length: 1, signed: false, progMin: 0,    progMax: 100),

        // --- Torque ---------------------------------------------------------
        CommonDidEntry(name: "Torque %",        unit: "%",     equation: "x - 125",          did: 0xF462, length: 1, signed: false, progMin: -20,  progMax: 120),
        // Nm estimate = percent * reference torque (PID 63 reads 500 Nm on this ECU).
        CommonDidEntry(name: "Torque",          unit: "Nm",    equation: "(x - 125) * 5",    did: 0xF462, length: 1, signed: false, progMin: -50,  progMax: 600),
        CommonDidEntry(name: "Friction Torque", unit: "%",     equation: "x - 125",          did: 0xF48E, length: 1, signed: false, progMin: 0,    progMax: 50),
        CommonDidEntry(name: "Torque Ref",      unit: "Nm",    equation: "x",                did: 0xF463, length: 2, signed: false, progMin: 0,    progMax: 800),

        // --- Electrical / misc ------------------------------------------------
        CommonDidEntry(name: "Battery Voltage", unit: "V",     equation: "x / 1000",         did: 0xF442, length: 2, signed: false, progMin: 8,    progMax: 16),
        CommonDidEntry(name: "Odometer",        unit: "km",    equation: "x * 0.1",          did: 0xF4A6, length: 4, signed: false, progMin: 0,    progMax: 500000),
        CommonDidEntry(name: "Dist Since Clear", unit: "km",   equation: "x",                did: 0xF431, length: 2, signed: false, progMin: 0,    progMax: 65535),
    ]
}
