import SwiftUI

/// Standard OBD-II Mode 01 reference values for correlation with UDS DIDs.
struct ObdReferenceView: View {
    @ObservedObject var session: ObdReferenceSession
    @ObservedObject var gaugeSession: GaugeSessionViewModel
    let transport: UdsTransport

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                header
                pickerPanel
                crossReferencePanel
                livePanel
                samplePanel
                exportPanel
                safetyNote
            }.padding()
        }
        .background(GETTheme.background.ignoresSafeArea())
        .navigationTitle("OBD-II Reference")
        .navigationBarTitleDisplayMode(.inline)
        .withTopLogo()
        .onAppear { gaugeSession.beginHslLogging(); session.attach(transport) }
        .onDisappear { session.stop(); gaugeSession.endHslLogging(resumeLive: false) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("GENERIC OBD-II REFERENCE").font(.system(size: 18, weight: .heavy)).foregroundColor(GETTheme.gold)
            Text("Read-only SAE Mode 01 values. Compare these known values with raw UDS DID samples under the same engine conditions.")
                .font(.system(size: 11)).foregroundColor(.gray)
        }
    }

    private var pickerPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            section("REFERENCE PID")
            Picker("PID", selection: $session.selectedPID) {
                ForEach(ObdReferenceSession.pids) { pid in
                    Text("\(pid.name) (01\(String(format: "%02X", pid.id)))").tag(pid.id)
                }
            }.pickerStyle(.menu).tint(GETTheme.gold)
            if let pid = ObdReferenceSession.pids.first(where: { $0.id == session.selectedPID }) {
                Text("Formula: \(pid.formula) · Unit: \(pid.unit)").font(GETTheme.monoFont(10)).foregroundColor(.gray)
            }
            HStack {
                Button("Read Once") { session.readOnce() }.buttonStyle(ObdPrimaryStyle()).disabled(session.isBusy)
                Button(session.isMonitoring ? "Stop" : "Monitor") {
                    if session.isMonitoring { session.stop() } else { session.startMonitor() }
                }.buttonStyle(ObdSecondaryStyle()).disabled(session.isBusy && !session.isMonitoring)
            }
            Button("Read All Reference PIDs") { session.pollAllOnce() }.buttonStyle(ObdSecondaryStyle()).disabled(session.isBusy)
        }.obdPanel()
    }

    private var crossReferencePanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            section("SYNCHRONIZED UDS CROSS-REFERENCE")
            Text("Poll one standard OBD PID, then read a UDS DID on the engine ECU. Each pair is timestamped for correlation.")
                .font(.system(size: 10)).foregroundColor(.gray)
            HStack {
                Text("UDS DID").font(.system(size: 11, weight: .semibold)).foregroundColor(.gray)
                TextField("F40C", text: $session.didText)
                    .font(GETTheme.monoFont(14)).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled().textFieldStyle(.roundedBorder).frame(maxWidth: 110)
                Spacer()
            }
            HStack {
                Button("Capture Pair") { session.readPairOnce() }.buttonStyle(ObdPrimaryStyle()).disabled(session.isBusy)
                Button(session.isMonitoring ? "Stop Pair" : "Monitor Pair") {
                    if session.isMonitoring { session.stop() } else { session.startPairMonitor() }
                }.buttonStyle(ObdSecondaryStyle()).disabled(session.isBusy && !session.isMonitoring)
            }
            if !session.crossSamples.isEmpty {
                Text("Paired samples · \(session.crossSamples.count)").font(.system(size: 10, weight: .bold)).foregroundColor(GETTheme.amber)
                ForEach(session.crossSamples.suffix(15).reversed()) { sample in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(DateFormatter.localizedString(from: sample.time, dateStyle: .none, timeStyle: .medium) + " · \(sample.durationMs) ms")
                            .font(GETTheme.monoFont(9)).foregroundColor(.gray)
                        Text("OBD 01\(String(format: "%02X", sample.pid.id))  \(sample.obdValue.map { String(format: "%.2f", $0) + " " + sample.pid.unit } ?? "N/A")  [\(sample.obdRaw)]")
                            .font(GETTheme.monoFont(10)).foregroundColor(GETTheme.gold)
                        Text("UDS \(String(format: "%04X", sample.did))  \(sample.udsRaw) · \(sample.outcome)")
                            .font(GETTheme.monoFont(10)).foregroundColor(.white)
                    }
                    Divider().overlay(GETTheme.border)
                }
            }
        }.obdPanel()
    }

    private var livePanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            section("LATEST VALUES")
            Text(session.status).font(GETTheme.monoFont(11)).foregroundColor(GETTheme.gold)
            if let error = session.errorMessage { Text(error).font(.system(size: 10)).foregroundColor(GETTheme.warningRed) }
            ForEach(session.latestSamples) { sample in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sample.pid.name).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                        Text("PID 01\(String(format: "%02X", sample.pid.id)) · raw \(sample.raw)").font(GETTheme.monoFont(9)).foregroundColor(.gray)
                    }
                    Spacer()
                    if let value = sample.value {
                        Text("\(value, specifier: "%.1f") \(sample.pid.unit)").font(GETTheme.monoFont(14)).foregroundColor(GETTheme.gold)
                    } else { Text(sample.outcome).font(GETTheme.monoFont(10)).foregroundColor(GETTheme.warningRed) }
                }
                Divider().overlay(GETTheme.border)
            }
            if session.latestSamples.isEmpty { Text("No OBD values read yet.").font(.system(size: 11)).foregroundColor(.gray) }
        }.obdPanel()
    }

    private var samplePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            section("CAPTURED SAMPLES · \(session.samples.count)")
            HStack {
                Button("Clear Samples") { session.clear() }.buttonStyle(ObdSecondaryStyle()).disabled(session.isBusy)
                Spacer()
                Text("TX 7DF → RX 7E8").font(GETTheme.monoFont(9)).foregroundColor(.gray)
            }
            ForEach(session.samples.suffix(30).reversed()) { sample in
                HStack(spacing: 6) {
                    Text(DateFormatter.localizedString(from: sample.time, dateStyle: .none, timeStyle: .medium))
                        .foregroundColor(.gray).frame(width: 68, alignment: .leading)
                    Text(String(format: "01%02X", sample.pid.id)).foregroundColor(GETTheme.amber).frame(width: 42)
                    Text(sample.raw).foregroundColor(.white).frame(maxWidth: .infinity, alignment: .leading)
                    Text(sample.value.map { String(format: "%.1f", $0) + " " + sample.pid.unit } ?? sample.outcome)
                        .foregroundColor(sample.value == nil ? GETTheme.warningRed : GETTheme.gold)
                }.font(GETTheme.monoFont(9))
            }
        }.obdPanel()
    }

    private var exportPanel: some View {
        ShareLink(item: session.reportText()) {
            Label("Export OBD-II Reference Log", systemImage: "square.and.arrow.up")
                .font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity).padding(11)
                .background(GETTheme.gold).foregroundColor(.black).cornerRadius(7)
        }.disabled(session.samples.isEmpty && session.crossSamples.isEmpty)
    }

    private var safetyNote: some View {
        Text("Read-only Mode 01 requests only. This screen does not change ECU sessions, clear faults, unlock security access, or write/program the ECU. Functional requests are filtered to the engine response ID 7E8. Keep the vehicle stationary during testing.")
            .font(.system(size: 10)).foregroundColor(.gray)
    }

    private func section(_ text: String) -> some View { Text(text).font(.system(size: 11, weight: .heavy)).foregroundColor(GETTheme.amber) }
}

private struct ObdPrimaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.bold().frame(maxWidth: .infinity).padding(10)
            .background(GETTheme.gold.opacity(configuration.isPressed ? 0.7 : 1)).foregroundColor(.black).cornerRadius(6)
    }
}
private struct ObdSecondaryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.bold().frame(maxWidth: .infinity).padding(10)
            .background(GETTheme.panelBackground).foregroundColor(GETTheme.gold)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(GETTheme.gold.opacity(0.6), lineWidth: 1)).cornerRadius(6)
    }
}
private extension View {
    func obdPanel() -> some View { padding(12).frame(maxWidth: .infinity, alignment: .leading).background(GETTheme.panelBackground).cornerRadius(8) }
}
