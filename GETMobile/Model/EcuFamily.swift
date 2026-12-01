import Foundation

/// The ECU families GET Mobile knows how to talk to. Everything that used to
/// assume "the ECU is a Simos18" (gauge catalog, default gauges, logger
/// defaults, which screens are offered) now asks the active family instead.
///
/// The choice is persisted in UserDefaults (not just in an ObservableObject)
/// so non-UI code such as `CommonDidCatalog` can resolve it without hopping
/// to the main actor.
enum EcuFamily: String, CaseIterable, Identifiable {
    /// VAG Simos18.x (MQB 2.0T etc.). The original, fully supported family.
    case simos18
    /// 2021-2023 Audi 3.0T (EA839 evo) with Bosch MG1CS002.
    /// ECU part 80A-907-559-N, 8HP TCU part 80A-927-156-N.
    case mg1cs002

    var id: String { rawValue }

    private static let storageKey = "GETMobile.ecuFamily"

    static var current: EcuFamily {
        get {
            UserDefaults.standard.string(forKey: storageKey).flatMap(EcuFamily.init(rawValue:)) ?? .simos18
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: storageKey)
        }
    }

    // MARK: Display

    var title: String {
        switch self {
        case .simos18: return "Simos18 (MQB 2.0T)"
        case .mg1cs002: return "Bosch MG1CS002 (Audi 3.0T 2021-23)"
        }
    }

    var shortTitle: String {
        switch self {
        case .simos18: return "Simos18"
        case .mg1cs002: return "MG1CS002"
        }
    }

    var detail: String {
        switch self {
        case .simos18:
            return "Full gauge catalog, HSL datalogger and flashing."
        case .mg1cs002:
            return "ECU 80A-907-559-N, 8HP TCU 80A-927-156-N. Gauges and standard logger use the OBD-mirrored F4xx DIDs verified from a real scan. HSL logging and flashing are Simos-only and are not offered."
        }
    }

    // MARK: CAN addressing (physical, ISO-TP 11-bit)

    var engineTxID: UInt16 { 0x7E0 }
    var engineRxID: UInt16 { 0x7E8 }

    /// 8HP TCU on MG1CS002 cars. 7E1/7E9 is the usual VAG location but it has
    /// NOT been confirmed from a scan yet - scan it with the UDS Explorer
    /// (Secondary module) before relying on it.
    var transmissionTxID: UInt16? { self == .mg1cs002 ? 0x7E1 : nil }
    var transmissionRxID: UInt16? { self == .mg1cs002 ? 0x7E9 : nil }

    // MARK: Capabilities - gate features that are Simos-specific

    /// HSL uses the 0x3E memory-list handler of the *patched Simos* application.
    var supportsHsl: Bool { self == .simos18 }

    /// The flash path (CBOOT patching, Simos block layout, SA2 scripts) is Simos18/DSG only.
    var supportsFlash: Bool { self == .simos18 }

    // MARK: Catalog + defaults

    var catalog: [CommonDidEntry] {
        switch self {
        case .simos18: return CommonDidCatalog.simos18Entries
        case .mg1cs002: return Mg1Cs002DidCatalog.all
        }
    }

    var defaultGaugeNames: [String] {
        switch self {
        case .simos18:
            return ["AFR", "Engine Speed", "Boost/Vacuum", "Ign Avg", "IAT", "Oil Temp"]
        case .mg1cs002:
            // No oil-temp PID (0x5C) on this ECU, so coolant takes the slot.
            return ["AFR", "Engine Speed", "Boost/Vacuum", "Timing Adv", "IAT", "Coolant Temp"]
        }
    }

    var defaultLoggerNames: Set<String> {
        switch self {
        case .simos18:
            return ["Engine Speed", "MAP", "PUT", "Lambda", "Torque", "Pedal Pos", "IAT", "Coolant Temp"]
        case .mg1cs002:
            return ["Engine Speed", "MAP", "Charge Pressure", "Lambda", "Torque", "Pedal Pos", "IAT", "Coolant Temp"]
        }
    }
}
