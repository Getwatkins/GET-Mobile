import Foundation
import SwiftUI

/// Read-only SAE J1979 Mode 01 polling for correlating standard OBD values
/// with manufacturer-specific UDS DIDs. Requests use functional CAN ID 0x7DF
/// and the engine response ID 0x7E8; no session changes or write services.
@MainActor
final class ObdReferenceSession: ObservableObject {
    struct PID: Identifiable, Hashable {
        let id: UInt8
        let name: String
        let unit: String
        let formula: String
        func decode(_ b: [UInt8]) -> Double? {
            guard !b.isEmpty else { return nil }
            switch id {
            case 0x04: return Double(b[0]) * 100.0 / 255.0
            case 0x05: return Double(Int(b[0]) - 40)
            case 0x0B: return Double(b[0])
            case 0x0C:
                guard b.count >= 2 else { return nil }; return Double(Int(b[0]) * 256 + Int(b[1])) / 4.0
            case 0x0D: return Double(b[0])
            case 0x0F: return Double(Int(b[0]) - 40)
            case 0x10:
                guard b.count >= 2 else { return nil }; return Double(Int(b[0]) * 256 + Int(b[1])) / 100.0
            case 0x11: return Double(b[0]) * 100.0 / 255.0
            case 0x2F: return Double(b[0]) * 100.0 / 255.0
            case 0x42:
                guard b.count >= 2 else { return nil }; return Double(Int(b[0]) * 256 + Int(b[1])) / 1000.0
            default: return nil
            }
        }
        var request: Data { Data([0x01, id]) }
    }

    static let pids: [PID] = [
        PID(id: 0x04, name: "Calculated load", unit: "%", formula: "A × 100 / 255"),
        PID(id: 0x05, name: "Coolant temperature", unit: "°C", formula: "A − 40"),
        PID(id: 0x0B, name: "Intake manifold pressure", unit: "kPa", formula: "A"),
        PID(id: 0x0C, name: "Engine RPM", unit: "rpm", formula: "(256A + B) / 4"),
        PID(id: 0x0D, name: "Vehicle speed", unit: "km/h", formula: "A"),
        PID(id: 0x0F, name: "Intake air temperature", unit: "°C", formula: "A − 40"),
        PID(id: 0x10, name: "MAF airflow", unit: "g/s", formula: "(256A + B) / 100"),
        PID(id: 0x11, name: "Throttle position", unit: "%", formula: "A × 100 / 255"),
        PID(id: 0x2F, name: "Fuel tank level", unit: "%", formula: "A × 100 / 255"),
        PID(id: 0x42, name: "Control module voltage", unit: "V", formula: "(256A + B) / 1000")
    ]

    struct Sample: Identifiable {
        let id = UUID()
        let time: Date
        let pid: PID
        let raw: String
        let value: Double?
        let durationMs: Int
        let outcome: String
    }

    struct CrossSample: Identifiable {
        let id = UUID()
        let time: Date
        let pid: PID
        let obdRaw: String
        let obdValue: Double?
        let did: UInt16
        let udsRaw: String
        let durationMs: Int
        let outcome: String
    }

    @Published var selectedPID: UInt8 = 0x0C
    @Published var didText = "F40C"
    @Published private(set) var samples: [Sample] = []
    @Published private(set) var crossSamples: [CrossSample] = []
    @Published private(set) var isBusy = false
    @Published private(set) var isMonitoring = false
    @Published private(set) var status = "Ready"
    @Published private(set) var errorMessage: String?
    private var transport: UdsTransport?
    private var task: Task<Void, Never>?

    var selected: PID { Self.pids.first(where: { $0.id == selectedPID }) ?? Self.pids[3] }
    var latestSamples: [Sample] {
        Self.pids.compactMap { pid in samples.last(where: { $0.pid.id == pid.id }) }
    }

    func attach(_ transport: UdsTransport) { self.transport = transport }
    func reset() { stop(); transport = nil; samples.removeAll(); crossSamples.removeAll(); errorMessage = nil; status = "Ready" }
    func clear() { guard !isBusy else { return }; samples.removeAll(); crossSamples.removeAll(); status = "Samples cleared" }

    func readPairOnce() {
        guard !isBusy else { return }
        guard let transport else { errorMessage = "No active diagnostic connection."; return }
        guard let did = UInt16(didText.trimmingCharacters(in: .whitespacesAndNewlines), radix: 16) else {
            errorMessage = "Enter a valid four-digit hexadecimal UDS DID."; return
        }
        isBusy = true; errorMessage = nil
        task = Task { await pollPair(selected, did: did, using: transport); isBusy = false; task = nil }
    }

    func startPairMonitor() {
        guard !isBusy else { return }
        guard let transport else { errorMessage = "No active diagnostic connection."; return }
        guard let did = UInt16(didText.trimmingCharacters(in: .whitespacesAndNewlines), radix: 16) else {
            errorMessage = "Enter a valid four-digit hexadecimal UDS DID."; return
        }
        isBusy = true; isMonitoring = true; errorMessage = nil
        task = Task {
            while !Task.isCancelled {
                await pollPair(selected, did: did, using: transport)
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            isMonitoring = false; isBusy = false; task = nil; status = "Cross-reference monitor stopped"
        }
    }

    func readOnce() {
        guard !isBusy else { return }
        guard let transport else { errorMessage = "No active diagnostic connection."; return }
        isBusy = true; errorMessage = nil
        task = Task { await poll(selected, using: transport); isBusy = false; task = nil }
    }

    func startMonitor() {
        guard !isBusy else { return }
        guard let transport else { errorMessage = "No active diagnostic connection."; return }
        isBusy = true; isMonitoring = true; errorMessage = nil
        task = Task {
            while !Task.isCancelled {
                await poll(selected, using: transport)
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            isMonitoring = false; isBusy = false; task = nil; status = "Monitor stopped"
        }
    }

    func pollAllOnce() {
        guard !isBusy else { return }
        guard let transport else { errorMessage = "No active diagnostic connection."; return }
        isBusy = true; errorMessage = nil
        task = Task {
            for pid in Self.pids {
                if Task.isCancelled { break }
                await poll(pid, using: transport)
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            isBusy = false; task = nil; status = "Reference sweep complete"
        }
    }

    func stop() { task?.cancel(); task = nil; isMonitoring = false; isBusy = false; status = "Stopped" }

    private func pollPair(_ pid: PID, did: UInt16, using transport: UdsTransport) async {
        let started = Date()
        do {
            let obd = try await transport.sendRequest(rxID: 0x7E8, txID: 0x7DF,
                                                      payload: pid.request, timeoutSeconds: 2.0)
            let obdBytes = [UInt8](obd)
            guard obdBytes.count >= 3, obdBytes[0] == 0x41, obdBytes[1] == pid.id else {
                throw NSError(domain: "OBD", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unexpected OBD response: \(obdBytes.map { String(format: "%02X", $0) }.joined(separator: " "))"])
            }
            let obdData = Array(obdBytes.dropFirst(2))
            let uds = try await transport.sendRequest(rxID: 0x7E8, txID: 0x7E0,
                                                      payload: Data([0x22, UInt8((did >> 8) & 0xFF), UInt8(did & 0xFF)]),
                                                      timeoutSeconds: 2.0)
            let udsBytes = [UInt8](uds)
            let udsPositive = udsBytes.count >= 3 && udsBytes[0] == 0x62 && udsBytes[1] == UInt8((did >> 8) & 0xFF) && udsBytes[2] == UInt8(did & 0xFF)
            let obdRaw = obdData.map { String(format: "%02X", $0) }.joined(separator: " ")
            let udsRaw = udsBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            let sample = CrossSample(time: started, pid: pid, obdRaw: obdRaw, obdValue: pid.decode(obdData),
                                     did: did, udsRaw: udsRaw, durationMs: Int(Date().timeIntervalSince(started) * 1000),
                                     outcome: udsPositive ? "OK" : "UDS NEGATIVE/UNEXPECTED")
            crossSamples.append(sample)
            if crossSamples.count > 2000 { crossSamples.removeFirst(crossSamples.count - 2000) }
            status = "Paired OBD PID 01\(String(format: "%02X", pid.id)) with UDS DID \(String(format: "%04X", did))"
        } catch {
            errorMessage = error.localizedDescription
            status = "Cross-reference request failed"
        }
    }

    private func poll(_ pid: PID, using transport: UdsTransport) async {
        let started = Date()
        do {
            // SAE functional request to the powertrain network. We intentionally
            // accept only the engine's 0x7E8 response for correlation with UDS.
            let response = try await transport.sendRequest(rxID: 0x7E8, txID: 0x7DF,
                                                           payload: pid.request, timeoutSeconds: 2.0)
            let bytes = [UInt8](response)
            guard bytes.count >= 3, bytes[0] == 0x41, bytes[1] == pid.id else {
                let raw = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
                samples.append(Sample(time: started, pid: pid, raw: raw, value: nil,
                                      durationMs: Int(Date().timeIntervalSince(started) * 1000), outcome: "UNEXPECTED"))
                status = "Unexpected response for PID \(String(format: "%02X", pid.id))"
                return
            }
            let data = Array(bytes.dropFirst(2))
            let value = pid.decode(data)
            let raw = data.map { String(format: "%02X", $0) }.joined(separator: " ")
            samples.append(Sample(time: started, pid: pid, raw: raw, value: value,
                                  durationMs: Int(Date().timeIntervalSince(started) * 1000), outcome: value == nil ? "SHORT" : "OK"))
            status = "PID \(String(format: "%02X", pid.id)) updated"
        } catch {
            samples.append(Sample(time: started, pid: pid, raw: "—", value: nil,
                                  durationMs: Int(Date().timeIntervalSince(started) * 1000), outcome: "NO RESPONSE"))
            status = "No response: \(pid.name)"
            errorMessage = error.localizedDescription
        }
        if samples.count > 3000 { samples.removeFirst(samples.count - 3000) }
    }

    func reportText() -> String {
        var lines = ["GET Mobile — Generic OBD-II Reference Report", "Exported: \(ISO8601DateFormatter().string(from: Date()))",
                     "Request: SAE J1979 Mode 01, functional CAN TX 7DF; engine response RX 7E8", "",
                     "Timestamp,PID,Name,Raw,Value,Unit,Duration ms,Outcome"]
        let formatter = ISO8601DateFormatter()
        for s in samples {
            let value = s.value.map { String(format: "%.3f", $0) } ?? ""
            lines.append("\(formatter.string(from: s.time)),01\(String(format: "%02X", s.pid.id)),\(s.pid.name),\"\(s.raw)\",\(value),\(s.pid.unit),\(s.durationMs),\(s.outcome)")
        }
        if !crossSamples.isEmpty {
            lines += ["", "Synchronized OBD + UDS cross-reference", "Timestamp,OBD PID,OBD raw,OBD value,UDS DID,UDS raw,Duration ms,Outcome"]
            for s in crossSamples {
                let value = s.obdValue.map { String(format: "%.3f", $0) } ?? ""
                lines.append("\(formatter.string(from: s.time)),01\(String(format: "%02X", s.pid.id)),\"\(s.obdRaw)\",\(value),\(String(format: "%04X", s.did)),\"\(s.udsRaw)\",\(s.durationMs),\(s.outcome)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
