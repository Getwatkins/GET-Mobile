import Foundation
import SwiftUI

/// Read-only UDS exploration for identifying which DIDs an ECU exposes.
/// Every transaction is retained with its raw request/response and timing so
/// the resulting report can be used to build a verified MD1 DID catalog.
@MainActor
final class UdsExplorerSession: ObservableObject {
    enum ModulePreset: String, CaseIterable, Identifiable {
        case engine
        case secondary

        var id: String { rawValue }
        var title: String { self == .engine ? "Engine ECU" : "Secondary module (unconfirmed)" }
        var txID: UInt16 { self == .engine ? 0x7E0 : 0x7E1 }
        var rxID: UInt16 { self == .engine ? 0x7E8 : 0x7E9 }
    }

    struct Transaction: Identifiable {
        let id = UUID()
        let timestamp: Date
        let did: UInt16
        let module: String
        let txID: UInt16
        let rxID: UInt16
        let request: String
        let response: String
        let outcome: String
        let detail: String
        let durationMs: Int

        var isPositive: Bool { outcome == "POSITIVE" }
    }

    @Published var selectedModule: ModulePreset = .engine
    @Published var didText = "F40C"
    @Published var scanStartText = "F400"
    @Published var scanEndText = "F4FF"
    @Published private(set) var transactions: [Transaction] = []
    @Published private(set) var isBusy = false
    @Published private(set) var isScanning = false
    @Published private(set) var isMonitoring = false
    @Published private(set) var progressText = "Ready"
    @Published private(set) var errorMessage: String?

    private var transport: UdsTransport?
    private var operationTask: Task<Void, Never>?

    var positiveCount: Int { transactions.filter(\.isPositive).count }
    var negativeCount: Int { transactions.filter { $0.outcome == "NEGATIVE" }.count }
    var errorCount: Int { transactions.filter { $0.outcome == "TIMEOUT" || $0.outcome == "ERROR" }.count }

    func attach(transport: UdsTransport) {
        self.transport = transport
    }

    func reset() {
        stop()
        transport = nil
        isBusy = false
        isScanning = false
        isMonitoring = false
        operationTask = nil
        transactions.removeAll()
        errorMessage = nil
        progressText = "Ready"
    }

    func clearLog() {
        guard !isBusy else { return }
        transactions.removeAll()
        errorMessage = nil
        progressText = "Log cleared"
    }

    func readSingleDID() {
        guard !isBusy else { return }
        guard let transport else {
            errorMessage = "No active diagnostic connection."
            return
        }
        guard let did = parseHex(didText), did <= 0xFFFF else {
            errorMessage = "Enter a valid 4-digit hexadecimal DID."
            return
        }
        isBusy = true
        errorMessage = nil
        operationTask = Task { await performRead(did, transport: transport) }
    }

    func scanRange() {
        guard !isBusy else { return }
        guard let transport else {
            errorMessage = "No active diagnostic connection."
            return
        }
        guard let start = parseHex(scanStartText), let end = parseHex(scanEndText), start <= end else {
            errorMessage = "Enter a valid DID range where the start is less than or equal to the end."
            return
        }
        guard end - start <= 0x03FF else {
            errorMessage = "Please scan no more than 1,024 DIDs at a time."
            return
        }

        isBusy = true
        isScanning = true
        errorMessage = nil
        operationTask = Task {
            await transport.abandonPendingOperation()
            let client = makeClient(transport: transport)
            let total = Int(end - start) + 1
            for offset in 0..<total {
                if Task.isCancelled { break }
                let did = start + UInt16(offset)
                progressText = String(format: "Scanning %04X (%d of %d)", did, offset + 1, total)
                await transact(did: did, client: client)
                // A small gap keeps the BLE/ELM interface from being flooded.
                try? await Task.sleep(nanoseconds: 35_000_000)
            }
            isScanning = false
            isBusy = false
            operationTask = nil
            if !Task.isCancelled { progressText = "Scan complete — \(total) DIDs checked" }
        }
    }

    func startMonitor() {
        guard !isBusy else { return }
        guard let transport else {
            errorMessage = "No active diagnostic connection."
            return
        }
        guard let did = parseHex(didText), did <= 0xFFFF else {
            errorMessage = "Enter a valid 4-digit hexadecimal DID."
            return
        }
        isBusy = true
        isMonitoring = true
        errorMessage = nil
        operationTask = Task {
            await transport.abandonPendingOperation()
            let client = makeClient(transport: transport)
            while !Task.isCancelled {
                progressText = String(format: "Monitoring DID %04X", did)
                await transact(did: did, client: client)
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            isMonitoring = false
            isBusy = false
            operationTask = nil
            progressText = "Monitor stopped"
        }
    }

    func stop() {
        guard isBusy else { return }
        operationTask?.cancel()
        let activeTransport = transport
        Task { await activeTransport?.abandonPendingOperation() }
        progressText = "Stopping after the current request..."
    }

    func reportText() -> String {
        let formatter = ISO8601DateFormatter()
        var lines = [
            "GET Mobile — UDS Explorer Report",
            "Module selector at export: \(selectedModule.title) (individual transaction rows retain their own address pair)",
            "Exported: \(formatter.string(from: Date()))",
            "Transactions: \(transactions.count)   Positive: \(positiveCount)   Negative: \(negativeCount)   Errors: \(errorCount)",
            "",
            "Timestamp, Module, TX ID, RX ID, DID, Request, Response, Outcome, Duration(ms), Detail"
        ]
        for item in transactions {
            let stamp = formatter.string(from: item.timestamp)
            let detail = item.detail.replacingOccurrences(of: "\"", with: "\"\"")
            lines.append("\(stamp),\(item.module),\(String(format: "%03X", item.txID)),\(String(format: "%03X", item.rxID)),\(String(format: "%04X", item.did)),\(item.request),\(item.response),\(item.outcome),\(item.durationMs),\"\(detail)\"")
        }
        return lines.joined(separator: "\n")
    }

    private func performRead(_ did: UInt16, transport: UdsTransport) async {
        await transport.abandonPendingOperation()
        await transact(did: did, client: makeClient(transport: transport))
        isBusy = false
        operationTask = nil
        progressText = String(format: "Read DID %04X", did)
    }

    private func makeClient(transport: UdsTransport) -> UdsClient {
        let client = UdsClient(transport: transport, rxID: selectedModule.rxID, txID: selectedModule.txID)
        // Unsupported DIDs normally return NRC 0x31 quickly. A shorter timeout
        // prevents a scan from stalling for several seconds on every missing DID.
        client.requestTimeoutSeconds = 1.5
        client.responsePendingTimeoutSeconds = 10
        return client
    }

    private func transact(did: UInt16, client: UdsClient) async {
        let request = Data([0x22, UInt8((did >> 8) & 0xFF), UInt8(did & 0xFF)])
        let started = Date()
        do {
            let response = try await client.sendRequest(request)
            guard !Task.isCancelled else { return }
            let bytes = [UInt8](response)
            let outcome: String
            let detail: String
            if bytes.count >= 3, bytes[0] == 0x62,
               bytes[1] == UInt8((did >> 8) & 0xFF), bytes[2] == UInt8(did & 0xFF) {
                outcome = "POSITIVE"
                detail = "Positive ReadDataByIdentifier response; payload length \(bytes.count - 3) byte(s)."
            } else if bytes.count >= 3, bytes[0] == 0x7F, bytes[1] == 0x22 {
                outcome = "NEGATIVE"
                detail = String(format: "Negative response NRC 0x%02X.", bytes[2])
            } else {
                outcome = "ERROR"
                detail = "Response did not match the requested DID/service."
            }
            append(did: did, request: request, response: response, outcome: outcome, detail: detail, started: started)
        } catch {
            guard !Task.isCancelled else { return }
            let description = error.localizedDescription
            let lowered = description.lowercased()
            let outcome = (lowered.contains("timeout") || lowered.contains("timed out")) ? "TIMEOUT" : "ERROR"
            append(did: did, request: request, response: Data(), outcome: outcome, detail: description, started: started)
        }
    }

    private func append(did: UInt16, request: Data, response: Data, outcome: String, detail: String, started: Date) {
        let duration = Int(Date().timeIntervalSince(started) * 1000)
        let item = Transaction(
            timestamp: started,
            did: did,
            module: selectedModule.title,
            txID: selectedModule.txID,
            rxID: selectedModule.rxID,
            request: hex(request),
            response: response.isEmpty ? "—" : hex(response),
            outcome: outcome,
            detail: detail,
            durationMs: duration
        )
        transactions.append(item)
        // Bound memory use during long live-monitor sessions.
        if transactions.count > 5000 { transactions.removeFirst(transactions.count - 5000) }
        if outcome == "ERROR" || outcome == "TIMEOUT" { errorMessage = detail }
    }

    private func parseHex(_ value: String) -> UInt16? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
        return UInt16(cleaned, radix: 16)
    }

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
