import Foundation
import SwiftUI

/// One of the 6 gauges. Mirrors DidSlot in Simos18DiagnosticsControl.xaml.cs -
/// holds which catalog entry this slot is reading and its most recent value.
@MainActor
final class GaugeSlot: ObservableObject, Identifiable {
    let id = UUID()

    @Published var selectedEntry: CommonDidEntry?
    @Published var displayText: String = "--"
    @Published var numericValue: Double = .nan
    @Published var observedMin: Double = .nan
    @Published var observedMax: Double = .nan
    @Published var enabled: Bool = true

    var gaugeMin: Double { selectedEntry?.progMin ?? 0 }
    var gaugeMax: Double {
        guard let e = selectedEntry else { return 255 }
        return e.progMax > e.progMin ? e.progMax : e.progMin + 1
    }
    var gaugeUnit: String { selectedEntry?.unit ?? "" }
    var gaugeLabel: String { selectedEntry?.name ?? "" }

    init(defaultName: String? = nil) {
        if let name = defaultName {
            selectedEntry = CommonDidCatalog.all.first { $0.name == name }
        }
    }

    func applyResponse(_ data: Data) {
        guard let entry = selectedEntry else { return }
        consecutiveFailures = 0
        let (text, numeric) = DidValueDecoder.decode(entry, from: data)
        displayText = text
        numericValue = numeric
        if numeric.isFinite {
            observedMin = observedMin.isFinite ? Swift.min(observedMin, numeric) : numeric
            observedMax = observedMax.isFinite ? Swift.max(observedMax, numeric) : numeric
        }
    }

    /// How many back-to-back misses before this slot actually blanks itself
    /// and reports up to the session banner. A WiFi-bridge transport (GVRET
    /// on a Macchina A0) drops the occasional frame under normal operation -
    /// see GvretWifiManager's own doc comments - and the next poll cycle is
    /// only ~250ms+request-time away, so a single miss recovers on its own
    /// well before it's worth flashing "--" and a red error at the person.
    /// Two in a row (roughly half a second of real signal loss) is treated
    /// as worth surfacing.
    private static let failureThreshold = 2
    private var consecutiveFailures = 0

    func applyError(_ message: String) {
        displayText = message
        numericValue = .nan
        observedMin = .nan
        observedMax = .nan
    }

    /// Records one failed read. Returns true once `failureThreshold` is
    /// reached (the gauge should now blank and the session should show the
    /// error banner); returns false for an isolated miss, which is silently
    /// absorbed - the gauge keeps showing its last known-good value.
    func recordFailure(_ message: String) -> Bool {
        consecutiveFailures += 1
        guard consecutiveFailures >= Self.failureThreshold else { return false }
        applyError(message)
        return true
    }

    /// Generates a smoothly moving fake value inside this DID's own real
    /// gauge range, purely so Demo Mode has something to show on the dial -
    /// not a simulation of real engine behavior, just enough motion to see
    /// the needle/digital styling and color changes working.
    func applyDemoValue(entry: CommonDidEntry, elapsed: TimeInterval) {
        let mid = (entry.progMin + entry.progMax) / 2
        let amplitude = (entry.progMax - entry.progMin) / 2 * 0.7
        let phase = Double(entry.did) // offsets each gauge so they don't all move in lockstep
        let value = mid + amplitude * sin(elapsed * 0.6 + phase)
        let rounded = (value * 100).rounded() / 100
        numericValue = rounded
        observedMin = observedMin.isFinite ? Swift.min(observedMin, rounded) : rounded
        observedMax = observedMax.isFinite ? Swift.max(observedMax, rounded) : rounded
        let unitSuffix = entry.unit.isEmpty ? "" : " \(entry.unit)"
        displayText = "\(entry.name): \(rounded)\(unitSuffix) (demo)"
    }
}

enum DashStyle: String, CaseIterable, Identifiable {
    case needle = "Needle", digital = "Digital", sport = "Sport Gauges"
    var id: String { rawValue }

    static var saved: DashStyle {
        let stored = UserDefaults.standard.string(forKey: "GETMobile.dashStyle") ?? ""
        if stored == "SQ5 Sport" { return .sport } // name used by the previous build
        return DashStyle(rawValue: stored) ?? .needle
    }
}

/// Orchestrates the 6 gauge slots and the live-read loop. Doesn't know or
/// care which of the 3 transports (ESP32 bridge, ELM327 WiFi, ELM327 BLE)
/// is actually connected - whichever one succeeds gets attached after the
/// fact via `attach(transport:)`, mirroring the Windows app's live-poll
/// thread (Simos18DiagnosticsControl's btnStartLive_Click / DidPollThread).
@MainActor
final class GaugeSessionViewModel: ObservableObject {
    @Published var slots: [GaugeSlot]
    /// Which ECU family the gauges/catalog are currently set up for.
    @Published private(set) var family: EcuFamily = EcuFamily.current
    @Published var isLive = false
    @Published var style = DashStyle.saved {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: "GETMobile.dashStyle") }
    }
    var isDigitalStyle: Bool {
        get { style == .digital }
        set { style = newValue ? .digital : .needle }
    }
    @Published var lastError: String?
    @Published var isDemoMode = false
    @Published private(set) var isSelectingGauge = false
    @Published private(set) var isHslActive = false

    private var uds: UdsClient?
    private var liveTask: Task<Void, Never>?
    private var demoStartTime = Date()

    /// Guards pollAllSlots() itself (not just readOnce/startLive
    /// individually) so no two poll cycles can ever run concurrently and
    /// race on the shared transport - which only allows one request in
    /// flight at a time. Without this, tapping "Read Once" more than once,
    /// or tapping it while "Start Live" is already running, causes
    /// overlapping reads that fail instantly (transport correctly refusing
    /// the second one) instead of waiting their turn - which looks exactly
    /// like every DID rapid-firing and failing instead of a clean 5-second
    /// wait per request.
    private var isPolling = false

    /// Per-request timeout used only for live gauge polling (Standard Logger,
    /// UDS Explorer and Diagnostics keep UdsClient's normal 5s/30s - they
    /// value a correct read over a fast failure). 1.5s is comfortably above
    /// every round trip seen on either BLE or the GVRET WiFi bridge in
    /// testing (consistently well under 150ms, multi-frame reads included),
    /// while cutting the worst case stall from 5s to 1.5s per dropped frame.
    private static let liveRequestTimeoutSeconds: Double = 1.5

    init() {
        self.slots = Self.savedNames(for: .current).map { GaugeSlot(defaultName: $0) }
    }

    private static func gaugeKey(_ family: EcuFamily) -> String { "GETMobile.gauges.\(family.rawValue)" }

    /// The user's saved layout, or the family defaults on first launch.
    private static func savedNames(for family: EcuFamily) -> [String] {
        UserDefaults.standard.stringArray(forKey: gaugeKey(family)) ?? family.defaultGaugeNames
    }

    /// Switches the whole app to another ECU family: persists the choice (which
    /// is what `CommonDidCatalog.all` reads), stops any live polling, and
    /// rebuilds the six gauges from that family's defaults - a DID picked for
    /// one ECU is meaningless (usually NRC 0x31) on the other.
    func selectFamily(_ newFamily: EcuFamily) {
        guard newFamily != family else { return }
        stopLive()
        EcuFamily.current = newFamily
        family = newFamily
        slots = Self.savedNames(for: newFamily).map { GaugeSlot(defaultName: $0) }
        lastError = nil
    }

    /// Call once a transport (any of the 3) reports it's ready.
    func attach(transport: UdsTransport) {
        uds = UdsClient(transport: transport)
    }

    func detach() {
        uds = nil
    }

    func readOnce() {
        Task { await pollAllSlots() }
    }

    func startLive() {
        // HSL owns the ECU until the user explicitly taps Done in the logger.
        // Never allow a SwiftUI lifecycle/update to restart normal DID polling
        // while HSL is active.
        guard !isHslActive else { return }
        guard liveTask == nil else { return }
        isLive = true
        liveTask = Task { [weak self] in
            // Defense in depth alongside stopLive()'s own cleanup - see
            // UdsTransport.abandonPendingOperation's doc comment.
            await self?.uds?.abandonPendingOperation()
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollAllSlots()
                try? await Task.sleep(nanoseconds: 250_000_000) // 4Hz; leaves the WiFi bridge more breathing room
            }
        }
    }

    /// Prevents any normal DID polling from restarting while the HSL logger owns
    /// the ECU connection. This remains true even if the logger view is rebuilt
    /// or dismissed unexpectedly after an HSL protocol error.
    func beginHslLogging() {
        // Claim the connection before cancelling Live so a new poll cycle cannot
        // start in the small hand-off window. Any already-running cycle is also
        // prevented from issuing its next DID request below.
        isHslActive = true
        stopLive()
    }

    func endHslLogging(resumeLive: Bool = false) {
        // Keep live polling stopped after HSL. The user explicitly starts Live
        // from the gauge screen, which prevents HSL/UDS polling from racing
        // during the logger handoff.
        isHslActive = false
        if resumeLive && !isDemoMode { startLive() }
    }

    func beginGaugeSelection() {
        isSelectingGauge = true
    }

    /// Saves only the slot the user just edited, so demo-mode filler never gets stored.
    func endGaugeSelection(_ slot: GaugeSlot) {
        isSelectingGauge = false
        guard let index = slots.firstIndex(where: { $0.id == slot.id }) else { return }
        var names = Self.savedNames(for: family)
        guard names.indices.contains(index) else { return }
        names[index] = slot.selectedEntry?.name ?? "" // "" = none
        UserDefaults.standard.set(names, forKey: Self.gaugeKey(family))
    }

    func stopLive() {
        liveTask?.cancel()
        liveTask = nil
        isLive = false
        // See HslLoggerSession.stop()'s doc comment - Task cancellation
        // alone can leave a wait stuck inside the transport for up to its
        // full timeout; this frees it immediately instead.
        Task { await uds?.abandonPendingOperation() }
    }

    /// Fills any slot that doesn't already have a DID picked with something
    /// visually interesting, purely so Demo Mode shows all 6 gauges moving
    /// instead of 3 real defaults + 3 blanks.
    func fillBlankSlotsForDemo() {
        let extras = ["AFR", "Boost/Vacuum", "Vehicle Speed"]
        var extraIndex = 0
        for slot in slots where slot.selectedEntry == nil {
            guard extraIndex < extras.count else { break }
            slot.selectedEntry = CommonDidCatalog.all.first { $0.name == extras[extraIndex] }
            extraIndex += 1
        }
    }

    private func pollAllSlots() async {
        guard !isHslActive else { return }
        guard !isPolling else { return }
        guard !isSelectingGauge else { return } // a previous cycle is still in flight - skip rather than race it
        isPolling = true
        defer { isPolling = false }

        for slot in slots where slot.enabled && slot.selectedEntry != nil {
            guard !isHslActive else { break }
            guard let entry = slot.selectedEntry else { continue }

            if isDemoMode {
                slot.applyDemoValue(entry: entry, elapsed: Date().timeIntervalSince(demoStartTime))
                continue
            }

            guard let uds else { continue } // no transport attached yet - shouldn't normally happen outside demo mode

            do {
                let response = try await uds.readDataByIdentifier(entry.did, timeoutSeconds: Self.liveRequestTimeoutSeconds)
                slot.applyResponse(response)
                lastError = nil
            } catch {
                // A single dropped frame is absorbed (see GaugeSlot.recordFailure) so
                // it doesn't blank the gauge or flash the banner - only a *sustained*
                // loss does. And since this loop awaits one slot at a time, the
                // shortened per-request timeout above keeps one bad request from
                // stalling every later gauge in this cycle for the full 5s.
                let message = "\(entry.name) (0x\(String(entry.did, radix: 16, uppercase: true))): \(error.localizedDescription)"
                if slot.recordFailure("--") {
                    lastError = message
                }
            }
        }
    }
}
