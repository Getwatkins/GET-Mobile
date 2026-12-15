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
    @Published var groupText = "5"
    @Published var groupScanStartText = "1"
    @Published var groupScanEndText = "60"
    @Published private(set) var groupReadLines: [String] = []
    @Published private(set) var isScanningGroups = false
    @Published private(set) var transactions: [Transaction] = []
    @Published private(set) var isBusy = false
    @Published private(set) var isScanning = false
    @Published private(set) var isMonitoring = false
    @Published private(set) var isRunningFlashReadinessProbe = false
    @Published private(set) var flashReadinessLines: [String] = []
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
        isRunningFlashReadinessProbe = false
        flashReadinessLines.removeAll()
        isScanningGroups = false
        groupReadLines.removeAll()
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

    /// Reads one "measuring block" group (service 0x21). See
    /// UdsClient.readLocalIdentifier for why this exists alongside the
    /// DID tools above: real transmission data (ATF temp, selector
    /// position, etc.) isn't in the DID/OBD-mirror range at all.
    func readSingleGroup() {
        guard !isBusy else { return }
        guard let transport else {
            errorMessage = "No active diagnostic connection."
            return
        }
        guard let group = UInt8(groupText.trimmingCharacters(in: .whitespaces)) else {
            errorMessage = "Enter a valid group number (0-255)."
            return
        }
        isBusy = true
        errorMessage = nil
        operationTask = Task {
            await transport.abandonPendingOperation()
            await self.transactGroup(group, client: self.makeClient(transport: transport))
            self.isBusy = false
            self.operationTask = nil
        }
    }

    func scanGroupRange() {
        guard !isBusy else { return }
        guard let transport else {
            errorMessage = "No active diagnostic connection."
            return
        }
        guard let start = UInt8(groupScanStartText.trimmingCharacters(in: .whitespaces)),
              let end = UInt8(groupScanEndText.trimmingCharacters(in: .whitespaces)),
              start <= end else {
            errorMessage = "Enter a valid group range where the start is less than or equal to the end (0-255)."
            return
        }
        isBusy = true
        isScanningGroups = true
        errorMessage = nil
        operationTask = Task {
            await transport.abandonPendingOperation()
            let client = self.makeClient(transport: transport)
            for group in start...end {
                if Task.isCancelled { break }
                self.progressText = "Reading group \(group) of \(end)"
                await self.transactGroup(group, client: client)
                try? await Task.sleep(nanoseconds: 35_000_000)
            }
            self.isScanningGroups = false
            self.isBusy = false
            self.operationTask = nil
            if !Task.isCancelled { self.progressText = "Group scan complete" }
        }
    }

    private func transactGroup(_ group: UInt8, client: UdsClient) async {
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        do {
            let data = try await client.readLocalIdentifier(group: group)
            let hexData = [UInt8](data).map { String(format: "%02X", $0) }.joined(separator: " ")
            groupReadLines.append("[\(stamp)] Group \(group): \(hexData.isEmpty ? "(empty)" : hexData)  (\(data.count) byte(s))")
        } catch {
            groupReadLines.append("[\(stamp)] Group \(group): \(error.localizedDescription)")
        }
    }

    func clearGroupLog() {
        guard !isBusy else { return }
        groupReadLines.removeAll()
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

    /// Read-only in the sense that matters: never computes or sends a
    /// SecurityAccess KEY, so nothing is ever unlocked. It DOES temporarily
    /// change diagnostic session (back to Default when finished, or on
    /// error) and requests a SecurityAccess SEED - the one exception to this
    /// screen's "only sends 0x22" safety note, called out explicitly in its
    /// own UI section rather than folded quietly into the DID tools above.
    ///
    /// Purpose: find out, on the actual ECU, (1) whether it even gates
    /// programming behind SecurityAccess and at which session, and (2) what
    /// that seed looks like - length, whether it's all-zero (which on VAG
    /// ECUs conventionally means "already unlocked" for that level), etc.
    /// Level 0x11 is the standard VAG SA2 "request seed" level - the exact
    /// same constant Flash/UnlockSequence.swift already uses for Simos18,
    /// not a guess. No key-computation script of any kind is involved here;
    /// this never gets far enough to need one.
    func runFlashReadinessProbe() {
        guard !isBusy else { return }
        guard let transport else {
            errorMessage = "No active diagnostic connection."
            return
        }
        isBusy = true
        isRunningFlashReadinessProbe = true
        errorMessage = nil
        flashReadinessLines.removeAll()
        operationTask = Task {
            await transport.abandonPendingOperation()
            let client = UdsClient(transport: transport, rxID: selectedModule.rxID, txID: selectedModule.txID)
            client.requestTimeoutSeconds = 3
            client.responsePendingTimeoutSeconds = 10
            await self.probeFlashReadiness(client: client)
            self.isBusy = false
            self.isRunningFlashReadinessProbe = false
            self.operationTask = nil
        }
    }

    private func probeLog(_ line: String) {
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        flashReadinessLines.append("[\(stamp)] \(line)")
    }

    /// Runs an async UDS call and reports how long it took alongside
    /// whether it succeeded, so every step of the probe can log its own
    /// timing next to its outcome instead of just a bare accept/reject.
    private func timedCall<T>(_ body: () async throws -> T) async -> (result: Result<T, Error>, ms: Int) {
        let start = Date()
        do {
            let value = try await body()
            return (.success(value), Int(Date().timeIntervalSince(start) * 1000))
        } catch {
            return (.failure(error), Int(Date().timeIntervalSince(start) * 1000))
        }
    }

    /// Reads one named channel from whichever catalog is active for the
    /// current `EcuFamily`, decoded the same way the gauges/logger do
    /// (`DidValueDecoder`). Returns nil - rather than guessing at a DID -
    /// when this family's verified catalog has no entry by that name, so
    /// this can never end up reading an unconfirmed DID just to fill in a
    /// log line.
    private func readSupplementalReading(_ name: String, client: UdsClient) async -> String? {
        guard let entry = EcuFamily.current.catalog.first(where: { $0.name == name }) else { return nil }
        do {
            let data = try await client.readDataByIdentifier(entry.did)
            let (text, _) = DidValueDecoder.decode(entry, from: data)
            return text
        } catch {
            return "\(name): read failed (\(error.localizedDescription))"
        }
    }

    private func probeFlashReadiness(client: UdsClient) async {
        probeLog("Flash readiness probe - \(selectedModule.title) (TX \(hexID(selectedModule.txID)) / RX \(hexID(selectedModule.rxID)))")
        probeLog("No SecurityAccess key will be computed or sent at any point. Ends by returning to Default session.")

        // Baseline readings up front, before any session change, so they
        // describe the conditions this specific run was actually tested
        // under - the point of logging these is to turn "same result
        // again" into comparable data across runs, not just a note.
        probeLog("Capturing baseline readings for this run...")
        if let voltage = await readSupplementalReading("Battery Voltage", client: client) {
            probeLog("  -> \(voltage)")
        } else {
            probeLog("  -> Battery Voltage: no verified DID for \(EcuFamily.current.shortTitle) in this catalog.")
        }
        if let gear = await readSupplementalReading("Gear", client: client) {
            probeLog("  -> Gear/PRNDL: \(gear)")
        } else {
            probeLog("  -> Gear/PRNDL: no verified DID for \(EcuFamily.current.shortTitle) - the TCU scan for this family found no standard PID covering gear position, so this can't be read automatically. Note it by hand if it might matter for this run.")
        }

        var activeSession: UdsSession = .default

        // Many VAG ECUs won't accept Programming directly from Default - they
        // require going through Extended first (Default -> Extended ->
        // Programming). So: try Programming directly first (some ECUs do
        // allow it); if that's refused, go to Extended, then retry
        // Programming FROM Extended before giving up on it. This is just
        // correct session sequencing per the ECU's own hierarchy, not an
        // attempt to find a way around anything - no SecurityAccess request
        // happens until a session is settled on below.
        probeLog("Requesting Programming session (0x10 02)...")
        let (directResult, directMs) = await timedCall { try await client.changeSession(.programming) }
        switch directResult {
        case .success:
            probeLog("  -> Accepted (\(directMs) ms) - ECU is now in Programming session.")
            activeSession = .programming
        case .failure(let error):
            probeLog("  -> Rejected after \(directMs) ms: \(error.localizedDescription)")
            probeLog("Requesting Extended Diagnostic session (0x10 03) instead...")
            let (extendedResult, extendedMs) = await timedCall { try await client.changeSession(.extendedDiagnostic) }
            switch extendedResult {
            case .success:
                probeLog("  -> Accepted (\(extendedMs) ms) - ECU is now in Extended Diagnostic session.")
                activeSession = .extendedDiagnostic

                probeLog("Retrying Programming session (0x10 02) now that Extended is active...")
                let (retryResult, retryMs) = await timedCall { try await client.changeSession(.programming) }
                switch retryResult {
                case .success:
                    probeLog("  -> Accepted (\(retryMs) ms) - ECU is now in Programming session.")
                    activeSession = .programming
                case .failure(let retryError):
                    probeLog("  -> Still rejected after \(retryMs) ms: \(retryError.localizedDescription)")
                    if let nre = retryError as? UdsNegativeResponseException, nre.negativeResponseCode == UdsNegativeResponseCode.conditionsNotCorrect.rawValue {
                        probeLog("  -> NRC 0x22 (conditionsNotCorrect) most commonly means an environmental precondition isn't met - on most ECUs, that the engine must be OFF. If key-on/engine-off already gave this same result on a previous run, compare this run's baseline readings above against that one: voltage, gear/PRNDL (where available), and how long each step above took are the variables most likely to explain the difference, if there is one.")
                    }
                    probeLog("Staying in Extended Diagnostic session for the SecurityAccess attempt below.")
                }
            case .failure(let extendedError):
                probeLog("  -> Rejected too after \(extendedMs) ms: \(extendedError.localizedDescription)")
                probeLog("Staying in Default session for the SecurityAccess attempt below - many ECUs will simply refuse it from here, which is itself useful to know.")
            }
        }

        probeLog("Requesting SecurityAccess seed at level 0x11 (standard VAG SA2 request-seed level) from \(activeSession) session...")
        let (seedResult, seedMs) = await timedCall { try await client.requestSeed(level: 0x11) }
        switch seedResult {
        case .success(let seed):
            let seedBytes = [UInt8](seed)
            let hexSeed = seedBytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            probeLog("  -> ECU returned a seed after \(seedMs) ms: \(hexSeed.isEmpty ? "(empty)" : hexSeed) (\(seedBytes.count) byte(s)).")
            if !seedBytes.isEmpty, !seedBytes.contains(where: { $0 != 0 }) {
                probeLog("  -> Seed is all-zero, which on VAG ECUs conventionally signals \"already unlocked\" for this level/session.")
            }
            probeLog("  -> Confirms this ECU answers SecurityAccess level 0x11 from \(activeSession) session and shows its seed length/format. Nothing was unlocked - no key was computed or sent.")
        case .failure(let error):
            probeLog("  -> Rejected after \(seedMs) ms: \(error.localizedDescription)")
            probeLog("  -> Level 0x11 isn't the level this ECU accepts from \(activeSession) session (already tried the standard Default -> Extended -> Programming sequence above). Finding the actual level would need documentation specific to this ECU/software version - not something to find by trying more numbers here.")
        }

        if activeSession != .default {
            probeLog("Returning to Default session (0x10 01)...")
            let (resetResult, resetMs) = await timedCall { try await client.changeSession(.default) }
            switch resetResult {
            case .success:
                probeLog("  -> Done (\(resetMs) ms).")
            case .failure(let error):
                probeLog("  -> Returning to Default session failed after \(resetMs) ms: \(error.localizedDescription). A power cycle (ignition off/on) will reset the ECU's session if it's still stuck in \(activeSession).")
            }
        }

        probeLog("Probe complete.")
    }

    private func hexID(_ value: UInt16) -> String {
        String(format: "0x%03X", value)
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
