import Foundation
import SwiftUI

struct DidLogSample: Identifiable {
    let id = UUID()
    let timestamp: Date
    let values: [String: Double]
}

/// A CSV datalogger built entirely on the same mechanism the gauges already
/// use successfully - sequential UDS 0x22 (ReadDataByIdentifier) requests,
/// one per selected channel, via CommonDidCatalog - instead of the Simos
/// HSL (0x3E) memory-list protocol that GVRET WiFi has never once gotten a
/// response from. Slower per-channel than HSL claims to be (each channel is
/// its own request/response round trip, same as a gauge read), but it's the
/// same path that's worked reliably every single time throughout this whole
/// investigation - just recording readings over time and exporting them
/// instead of only showing the latest one on a dial.
@MainActor
final class DidLoggerSession: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var startDate: Date?
    @Published private(set) var latestValues: [String: Double] = [:]
    @Published private(set) var samples: [DidLogSample] = []
    @Published var selectedNames: Set<String> = EcuFamily.current.defaultLoggerNames
    @Published var lastError: String?

    private weak var transport: UdsTransport?
    private var uds: UdsClient?
    private var task: Task<Void, Never>?
    private var logFileURL: URL?

    var selectedEntries: [CommonDidEntry] {
        CommonDidCatalog.all.filter { selectedNames.contains($0.name) }
    }

    var duration: TimeInterval {
        guard let startDate else { return 0 }
        return Date().timeIntervalSince(startDate)
    }

    /// Drops channel names that don't exist in the active ECU family's catalog
    /// (e.g. "PUT" after switching Simos18 -> MG1CS002) and falls back to that
    /// family's default channel set if nothing valid is left.
    func syncSelectionToFamily() {
        let valid = Set(CommonDidCatalog.all.map(\.name))
        let kept = selectedNames.intersection(valid)
        selectedNames = kept.isEmpty ? EcuFamily.current.defaultLoggerNames.intersection(valid) : kept
    }

    func attach(transport: UdsTransport) {
        syncSelectionToFamily()
        self.stop()
        self.transport = transport
        self.uds = UdsClient(transport: transport)
        self.uds?.requestTimeoutSeconds = 3
    }

    func detach() {
        stop()
        uds = nil
        transport = nil
    }

    func start() {
        guard !isRunning, !isStarting, let uds else { return }
        guard !selectedEntries.isEmpty else {
            lastError = "Select at least one channel."
            return
        }
        isStarting = true
        lastError = nil
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            // Defense in depth alongside stop()'s own cleanup - see
            // UdsTransport.abandonPendingOperation's doc comment.
            await self.transport?.abandonPendingOperation()
            await MainActor.run {
                self.isRunning = true
                self.isStarting = false
                self.startDate = Date()
                self.sampleCount = 0
                self.samples.removeAll(keepingCapacity: true)
                self.latestValues.removeAll()
            }
            await self.pollLoop(uds: uds)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        isRunning = false
        isStarting = false
        // See HslLoggerSession.stop()'s doc comment - Task cancellation
        // alone can leave a wait stuck inside the transport for up to its
        // full timeout; this frees it immediately instead.
        Task { await transport?.abandonPendingOperation() }
    }

    func clear() {
        samples.removeAll()
        latestValues.removeAll()
        sampleCount = 0
        startDate = nil
        lastError = nil
        consecutiveFailuresByName.removeAll()
    }

    func exportCSV() throws -> URL {
        let entries = selectedEntries
        let columns = entries.map(\.name)
        var csv = "Time,Elapsed (s)" + columns.map { ",\(csvEscape($0))" }.joined() + "\n"
        let start = startDate ?? samples.first?.timestamp ?? Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for sample in samples {
            let elapsed = sample.timestamp.timeIntervalSince(start)
            var row = "\(csvEscape(formatter.string(from: sample.timestamp))),\(String(format: "%.3f", elapsed))"
            for entry in entries {
                if let value = sample.values[entry.name] {
                    row += ",\(String(format: "%.6f", value))"
                } else {
                    row += ","
                }
            }
            csv += row + "\n"
        }
        let name = "GETMobile_DIDLog_\(timestampFileName(start)).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try csv.data(using: .utf8)?.write(to: url, options: .atomic)
        logFileURL = url
        return url
    }

    /// Per-channel timeout used only inside the logging loop below. A
    /// WiFi-bridge transport (GVRET on a Macchina A0) drops the occasional
    /// frame under normal operation, and with 30-40+ channels in a row,
    /// multi-frame DIDs (which need 3 CAN frames instead of 1: first frame,
    /// flow control, consecutive frame) are the ones most likely to eat a
    /// drop. `attach()`'s own 3.0s connection-level timeout is left alone -
    /// this only shortens the budget for one DID inside the loop, so a miss
    /// costs ~1s here instead of the full 3.0s. Measured round trips (even
    /// multi-frame ones) stay well under 150ms, so 1.0s is a comfortable margin.
    private static let perChannelTimeoutSeconds: Double = 1.0

    /// How many consecutive misses on the SAME channel before this loop
    /// actually surfaces `lastError`. One isolated drop leaves that single
    /// cell blank in the CSV row (unchanged, and already correct - the data
    /// just wasn't read that cycle) but is otherwise silent, matching the
    /// same reasoning as GaugeSlot.recordFailure: a lone miss recovers on
    /// its own well before it's worth flashing an error at the person.
    private static let errorBannerThreshold = 2
    private var consecutiveFailuresByName: [String: Int] = [:]

    /// One full pass over every selected channel is one CSV row. Each
    /// channel is its own complete request/response round trip - the exact
    /// same pattern GaugeSessionViewModel.pollAllSlots() already uses
    /// successfully, just recording every reading instead of only the most
    /// recent one. No artificial delay needed between channels: each read
    /// already waits for its own response before the next one starts, so
    /// there's no multi-frame burst for the WiFi bridge to choke on - the
    /// exact failure mode that's plagued the HSL path all along simply
    /// doesn't apply here.
    private func pollLoop(uds: UdsClient) async {
        while !Task.isCancelled {
            var row: [String: Double] = [:]
            for entry in selectedEntries {
                guard !Task.isCancelled else { return }
                do {
                    let response = try await uds.readDataByIdentifier(entry.did, timeoutSeconds: Self.perChannelTimeoutSeconds)
                    let (_, numeric) = DidValueDecoder.decode(entry, from: response)
                    if numeric.isFinite {
                        row[entry.name] = numeric
                    }
                    consecutiveFailuresByName[entry.name] = 0
                } catch {
                    let failures = (consecutiveFailuresByName[entry.name] ?? 0) + 1
                    consecutiveFailuresByName[entry.name] = failures
                    if failures >= Self.errorBannerThreshold {
                        let message = "\(entry.name) (0x\(String(entry.did, radix: 16, uppercase: true))): \(error.localizedDescription)"
                        await MainActor.run {
                            self.lastError = message
                        }
                    }
                    // That channel's cell is left out of `row` for this one CSV
                    // row (exportCSV already writes a blank cell for a missing
                    // key) - the row itself still completes and logging continues.
                }
            }
            guard !Task.isCancelled else { return }
            let sample = DidLogSample(timestamp: Date(), values: row)
            await MainActor.run {
                self.samples.append(sample)
                self.sampleCount = self.samples.count
                self.latestValues = row
            }
        }
    }

    private func csvEscape(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private func timestampFileName(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        return formatter.string(from: date)
    }
}
