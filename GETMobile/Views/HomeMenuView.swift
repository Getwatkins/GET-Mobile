import SwiftUI

/// The screen shown right after connecting (or entering demo mode) - picks
/// between the three main features instead of dumping everything onto one
/// long scrolling gauges screen. Each button pushes onto the shared nav
/// path, so the system back arrow returns here from any depth.
struct HomeMenuView: View {
    @ObservedObject var session: GaugeSessionViewModel
    @Binding var demoModeActive: Bool
    let transport: UdsTransport?
    let onDisconnect: () -> Void
    @Binding var path: [HomeRoute]

    @State private var showGvretLog = false
    @State private var showBridgeLog = false

    // Explicit, screen-derived sizing rather than aspect-ratio math: each
    // tile is exactly half the screen wide (so, with zero grid spacing,
    // all 4 tiles - 2 columns x 2 rows - butt up against each other and
    // both screen edges with no gaps) and a fixed fraction of the screen
    // tall, generous enough that content can never need more room than
    // it's given. That last part matters: the previous aspect-ratio-based
    // sizing computed height purely from width, and cornerRadius() clips
    // to that box - so "Diagnostics" (the longest title) could render
    // taller than the box once wrapped, and get its bottom sliced off.
    // A fixed height with real headroom means that can't happen.
    private var tileWidth: CGFloat { UIScreen.main.bounds.width / 2 }
    // Sized so all three rows (Gauges/Logging, Flash/Diagnostics, Performance)
    // fit on screen together: screen height minus the logo/nav area and the
    // home-indicator inset, split three ways.
    private var tileHeight: CGFloat { max(150, (UIScreen.main.bounds.height - 200) / 3) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if session.isDemoMode {
                    Text("DEMO MODE — values are simulated, not from a real ECU")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(GETTheme.amber)
                }

                ecuFamilyPicker

                // Fixed-width columns matching tileWidth exactly (rather than
                // .flexible()) so there's no rounding gap between the two
                // columns or at the screen edges.
                VStack(spacing: 0) {
                    LazyVGrid(columns: [GridItem(.fixed(tileWidth), spacing: 0), GridItem(.fixed(tileWidth), spacing: 0)], spacing: 0) {
                        tile(title: "Gauges", imageName: "IconGauge", tint: GETTheme.amber) {
                            path.append(.gauges)
                        }

                        tile(title: "Logging", imageName: "IconLog", tint: GETTheme.gold) {
                            path.append(.logging)
                        }

                        // Always shown, including Demo mode, so every screen can be
                        // viewed with no vehicle (Demo uses a stub transport that
                        // can't reach an ECU).
                        // Flashing is Simos18/DSG-only. On any other ECU family the
                        // tile stays visible but inert so nobody can point the Simos
                        // flash path at the wrong ECU.
                        tile(title: session.family.supportsFlash ? "Flash ECU" : "Flash ECU\n(not available for \(session.family.shortTitle))",
                             imageName: "IconFlash", tint: GETTheme.warningRed) {
                            guard session.family.supportsFlash else { return }
                            session.stopLive()
                            path.append(.flash)
                        }
                        .opacity(session.family.supportsFlash ? 1 : 0.35)
                        .disabled(!session.family.supportsFlash)

                        tile(title: "Diagnostics", imageName: "IconDiag", tint: GETTheme.gold) {
                            session.stopLive()
                            path.append(.diagnostics)
                        }
                    }

                    // Performance sits centered under the 2x2 grid.
                    tile(title: "Performance", imageName: "IconPerf", tint: GETTheme.gold) {
                        path.append(.performance)
                    }
                    .frame(maxWidth: .infinity)
                }

                diagnosticsLinks

                Button(session.isDemoMode ? "Exit Demo Mode" : "Disconnect", role: .destructive) {
                    session.stopLive()
                    if session.isDemoMode {
                        session.isDemoMode = false
                        demoModeActive = false
                    } else {
                        onDisconnect()
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .padding(.top, 12)
        }
        .background(GETTheme.background.ignoresSafeArea())
        .navigationTitle("GET Mobile")
        .navigationBarTitleDisplayMode(.inline)
        .withTopLogo()
    }

    /// Chooses which ECU family the gauges, loggers and catalog are built for.
    private var ecuFamilyPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("ECU family").foregroundColor(.gray).font(.system(size: 13))
                Spacer()
                Menu {
                    ForEach(EcuFamily.allCases) { family in
                        Button {
                            session.selectFamily(family)
                        } label: {
                            if family == session.family {
                                Label(family.title, systemImage: "checkmark")
                            } else {
                                Text(family.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(session.family.title)
                            .font(.system(size: 14, weight: .semibold))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 11))
                    }
                    .foregroundColor(GETTheme.amber)
                }
            }
            Text(session.family.detail)
                .font(.system(size: 11))
                .foregroundColor(.gray)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(GETTheme.panelBackground)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(GETTheme.border, lineWidth: 1))
        .cornerRadius(6)
        .padding(.horizontal)
    }

    private func tile(title: String, imageName: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 12) {
                // Custom artwork (Assets.xcassets/Icon*.imageset), shared with
                // the CarPlay screens.
                Image(imageName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 80, height: 80)
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(nil)
                    // Forces the text to report (and get) its full needed
                    // height for however many lines it wraps to, instead of
                    // being squeezed/truncated by the layout around it.
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
            .frame(width: tileWidth, height: tileHeight)
            .background(GETTheme.panelBackground)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(tint.opacity(0.6), lineWidth: 1))
            .cornerRadius(4)
        }
    }

    @ViewBuilder
    private var diagnosticsLinks: some View {
        if let gvret = transport as? GvretWifiManager {
            Button {
                showGvretLog = true
            } label: {
                Label("GVRET Diagnostic Log", systemImage: "list.bullet.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(8)
                    .background(GETTheme.panelBackground)
                    .foregroundColor(GETTheme.amber)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(GETTheme.amber, lineWidth: 1))
                    .cornerRadius(6)
            }
            .padding(.horizontal)
            .sheet(isPresented: $showGvretLog) {
                GvretDebugLogView(manager: gvret)
            }
        }

        if let bridge = transport as? BridgeManager {
            Button {
                showBridgeLog = true
            } label: {
                Label("Bridge Diagnostic Log", systemImage: "list.bullet.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(8)
                    .background(GETTheme.panelBackground)
                    .foregroundColor(GETTheme.amber)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(GETTheme.amber, lineWidth: 1))
                    .cornerRadius(6)
            }
            .padding(.horizontal)
            .sheet(isPresented: $showBridgeLog) {
                BridgeDebugLogView(manager: bridge)
            }
        }
    }
}
