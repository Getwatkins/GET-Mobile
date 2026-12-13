import SwiftUI

/// Read-only UDS transaction explorer used to discover MD1 data identifiers.
struct UdsExplorerView: View {
    @ObservedObject var explorer: UdsExplorerSession
    @ObservedObject var gaugeSession: GaugeSessionViewModel
    let transport: UdsTransport

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                moduleSection
                singleReadSection
                scanSection
                groupReaderSection
                flashReadinessSection
                statusSection
                transactionSection
                exportSection
                safetyNote
            }
            .padding()
        }
        .background(GETTheme.background.ignoresSafeArea())
        .navigationTitle("UDS Explorer")
        .navigationBarTitleDisplayMode(.inline)
        .withTopLogo()
        .onAppear {
            gaugeSession.beginHslLogging()
            explorer.attach(transport: transport)
        }
        .onDisappear {
            explorer.stop()
            gaugeSession.endHslLogging(resumeLive: false)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("MD1 UDS EXPLORER")
                .font(.system(size: 19, weight: .heavy))
                .foregroundColor(GETTheme.gold)
            Text("Read-only testing of UDS service 0x22. Raw requests, responses, NRCs and timing are recorded for analysis.")
                .font(.system(size: 12))
                .foregroundColor(.gray)
        }
    }

    private var moduleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("CAN MODULE")
            Picker("Module", selection: $explorer.selectedModule) {
                ForEach(UdsExplorerSession.ModulePreset.allCases) { preset in
                    Text(preset == .engine ? "Engine" : "Secondary").tag(preset)
                }
            }
            .pickerStyle(.segmented)
            HStack {
                canID("TX", value: explorer.selectedModule.txID)
                canID("RX", value: explorer.selectedModule.rxID)
            }
            Text(explorer.selectedModule == .engine
                 ? "Primary engine ECU address pair from the vehicle capture."
                 : "Secondary responding module. Its identity has not yet been confirmed; it may be the TCU.")
                .font(.system(size: 10))
                .foregroundColor(.gray)
        }
        .panel()
        .disabled(explorer.isBusy)
    }

    private var singleReadSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("READ A DID")
            HStack {
                Text("DID")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.gray)
                TextField("F40C", text: $explorer.didText)
                    .font(GETTheme.monoFont(16))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 110)
                Button("Read Once") { explorer.readSingleDID() }
                    .buttonStyle(GETPrimaryButtonStyle())
                    .disabled(explorer.isBusy)
            }
            HStack {
                Button(explorer.isMonitoring ? "Stop Monitor" : "Repeat DID") {
                    if explorer.isMonitoring { explorer.stop() } else { explorer.startMonitor() }
                }
                .buttonStyle(GETSecondaryButtonStyle())
                .disabled(explorer.isBusy && !explorer.isMonitoring)
                Text("Repeats after each response with a 500 ms pause.")
                    .font(.system(size: 10))
                    .foregroundColor(.gray)
            }
        }
        .panel()
    }

    private var scanSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("DID RANGE SCAN")
            HStack {
                hexField("Start", text: $explorer.scanStartText)
                hexField("End", text: $explorer.scanEndText)
            }
            Text("Default range F400–F4FF includes several identifiers seen in your earlier capture. Keep scans to a few hundred DIDs while testing over BLE.")
                .font(.system(size: 10))
                .foregroundColor(.gray)
            HStack {
                Button(explorer.isScanning ? "Stop Scan" : "Start Scan") {
                    if explorer.isScanning { explorer.stop() } else { explorer.scanRange() }
                }
                .buttonStyle(GETPrimaryButtonStyle())
                .disabled(explorer.isBusy && !explorer.isScanning)
                Button("Clear Log") { explorer.clearLog() }
                    .buttonStyle(GETSecondaryButtonStyle())
                    .disabled(explorer.isBusy)
            }
        }
        .panel()
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("SESSION STATUS")
            Text(explorer.progressText)
                .font(GETTheme.monoFont(12))
                .foregroundColor(GETTheme.gold)
            HStack(spacing: 14) {
                countLabel("Positive", count: explorer.positiveCount, color: .green)
                countLabel("Negative", count: explorer.negativeCount, color: GETTheme.amber)
                countLabel("Errors", count: explorer.errorCount, color: GETTheme.warningRed)
            }
            if let error = explorer.errorMessage {
                Text(error).font(.system(size: 11)).foregroundColor(GETTheme.warningRed)
            }
        }
        .panel()
    }

    private var transactionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("RAW TRANSACTIONS · \(explorer.transactions.count)")
            if explorer.transactions.isEmpty {
                Text("No requests recorded yet.")
                    .font(.system(size: 11)).foregroundColor(.gray)
            } else {
                ForEach(explorer.transactions.reversed()) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(item.module) · DID \(String(format: "%04X", item.did))")
                                .font(GETTheme.monoFont(13)).foregroundColor(.white)
                            Spacer()
                            Text(item.outcome)
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundColor(item.isPositive ? .green : (item.outcome == "NEGATIVE" ? GETTheme.amber : GETTheme.warningRed))
                            Text("\(item.durationMs) ms")
                                .font(GETTheme.monoFont(10)).foregroundColor(.gray)
                        }
                        Text("TX  \(item.request)")
                        Text("RX  \(item.response)")
                        Text(item.detail)
                            .foregroundColor(.gray)
                        Text(DateFormatter.localizedString(from: item.timestamp, dateStyle: .none, timeStyle: .medium))
                            .foregroundColor(.gray)
                    }
                    .font(GETTheme.monoFont(10))
                    .padding(.vertical, 7)
                    if item.id != explorer.transactions.first?.id { Divider().overlay(GETTheme.border) }
                }
            }
        }
        .panel()
    }

    private var groupReaderSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("MEASURING BLOCK READER (0x21)")
            Text("The DID tools above mirror the generic legislated OBD PID set - no standard PID exists for things like gear/selector position, ATF temperature or torque converter lockup, so they never show up there. This reads VAG's older \"measuring block\" scheme by group number instead (the one Ross-Tech's own VCDS documentation describes). Bytes are shown raw and undecoded - there's no verified field layout for any group on this ECU yet, so nothing here is guessed.")
                .font(.system(size: 10))
                .foregroundColor(.gray)
            HStack {
                Text("Group")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.gray)
                TextField("5", text: $explorer.groupText)
                    .keyboardType(.numberPad)
                    .font(GETTheme.monoFont(16))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 70)
                Button("Read Once") { explorer.readSingleGroup() }
                    .buttonStyle(GETPrimaryButtonStyle())
                    .disabled(explorer.isBusy)
            }
            HStack {
                hexField("Start", text: $explorer.groupScanStartText)
                hexField("End", text: $explorer.groupScanEndText)
            }
            Text("Groups 1-60 covers the range most VAG measuring blocks have historically used, per Ross-Tech's public documentation - a starting point, not a guarantee this ECU uses the same numbering.")
                .font(.system(size: 10))
                .foregroundColor(.gray)
            HStack {
                Button(explorer.isScanningGroups ? "Stop Scan" : "Scan Groups") {
                    if explorer.isScanningGroups { explorer.stop() } else { explorer.scanGroupRange() }
                }
                .buttonStyle(GETPrimaryButtonStyle())
                .disabled(explorer.isBusy && !explorer.isScanningGroups)
                Button("Clear Log") { explorer.clearGroupLog() }
                    .buttonStyle(GETSecondaryButtonStyle())
                    .disabled(explorer.isBusy)
            }

            if !explorer.groupReadLines.isEmpty {
                ScrollView {
                    Text(explorer.groupReadLines.joined(separator: "\n"))
                        .font(GETTheme.monoFont(10))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 220)
                .padding(8)
                .background(Color.black.opacity(0.25))
                .cornerRadius(6)

                ShareLink(item: explorer.groupReadLines.joined(separator: "\n")) {
                    Label("Share Group Log", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(GETTheme.amber)
                }
            }
        }
        .panel()
    }

    private var flashReadinessSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("FLASH READINESS PROBE")
            Text("Checks whether this ECU gates programming behind SecurityAccess, and what its seed looks like, WITHOUT ever computing or sending a key. Temporarily requests a Programming or Extended Diagnostic session, requests a SecurityAccess seed at the standard VAG level 0x11, then returns to Default session. No key, no write, no unlock, no programming - the one exception on this screen to \"only sends 0x22\" (see the safety note below).")
                .font(.system(size: 10))
                .foregroundColor(.gray)
            Button(explorer.isRunningFlashReadinessProbe ? "Running..." : "Run Flash Readiness Probe") {
                explorer.runFlashReadinessProbe()
            }
            .buttonStyle(GETPrimaryButtonStyle())
            .disabled(explorer.isBusy && !explorer.isRunningFlashReadinessProbe)

            if !explorer.flashReadinessLines.isEmpty {
                ScrollView {
                    Text(explorer.flashReadinessLines.joined(separator: "\n"))
                        .font(GETTheme.monoFont(10))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 220)
                .padding(8)
                .background(Color.black.opacity(0.25))
                .cornerRadius(6)

                ShareLink(item: explorer.flashReadinessLines.joined(separator: "\n")) {
                    Label("Share Probe Log", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(GETTheme.amber)
                }
            }
        }
        .panel()
        .disabled(explorer.isBusy && !explorer.isRunningFlashReadinessProbe)
    }

    private var exportSection: some View {
        ShareLink(item: explorer.reportText()) {
            Label("Export UDS Diagnostic Report", systemImage: "square.and.arrow.up")
                .font(.system(size: 13, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(11)
                .background(GETTheme.gold)
                .foregroundColor(.black)
                .cornerRadius(7)
        }
        .disabled(explorer.transactions.isEmpty)
    }

    private var safetyNote: some View {
        Text("The DID tools and the Measuring Block Reader above only ever read (0x22 or 0x21) and never change diagnostic sessions, write data, clear faults, or touch security access. The Flash Readiness Probe is the one exception: it changes session temporarily and requests a SecurityAccess seed, but still never computes or sends a key, writes, or programs anything - see its own section for exactly what it does. Keep the vehicle stationary during testing.")
            .font(.system(size: 10))
            .foregroundColor(.gray)
            .padding(.horizontal, 2)
    }

    private func sectionTitle(_ value: String) -> some View {
        Text(value).font(.system(size: 12, weight: .heavy)).foregroundColor(GETTheme.amber)
    }

    private func canID(_ label: String, value: UInt16) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9, weight: .bold)).foregroundColor(.gray)
            Text(String(format: "0x%03X", value)).font(GETTheme.monoFont(14)).foregroundColor(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hexField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundColor(.gray)
            TextField("F400", text: text)
                .font(GETTheme.monoFont(14))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
        }
    }

    private func countLabel(_ title: String, count: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)").font(GETTheme.monoFont(16)).foregroundColor(color)
            Text(title).font(.system(size: 9)).foregroundColor(.gray)
        }
    }
}

private extension View {
    func panel() -> some View {
        self.padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(GETTheme.panelBackground)
            .cornerRadius(8)
    }
}

private struct GETPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .bold))
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(GETTheme.gold.opacity(configuration.isPressed ? 0.7 : 1))
            .foregroundColor(.black).cornerRadius(6)
    }
}

private struct GETSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(GETTheme.panelBackground)
            .foregroundColor(GETTheme.amber)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(GETTheme.amber, lineWidth: 1))
            .cornerRadius(6)
    }
}
