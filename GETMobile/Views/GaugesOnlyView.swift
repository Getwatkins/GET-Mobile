import SwiftUI

/// Just the gauge grid + live-polling controls now - HSL/Standard logging,
/// flashing, and diagnostics moved out to their own sections reachable from
/// the home hub instead of being crammed onto this one scrolling screen.
struct GaugesOnlyView: View {
    @ObservedObject var session: GaugeSessionViewModel

    /// `.compact` is the reliable iPhone-landscape signal (unlike
    /// horizontalSizeClass, which stays .compact in BOTH orientations on
    /// most iPhones) - this is what actually changes the layout below.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscapeCompact: Bool { verticalSizeClass == .compact }

    /// 2 columns in portrait (unchanged). 3 in landscape: with a square
    /// aspectRatio(1, .fit) gauge dial sized by its column's width, keeping
    /// 2 columns in landscape just makes each dial far TALLER (columns get
    /// much wider on a landscape screen, and height follows width 1:1) -
    /// exactly backwards from what a short landscape viewport needs. 3
    /// columns both narrows (so each dial shrinks) and drops the grid from
    /// 3 rows to 2 for 6 gauges.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: isLandscapeCompact ? 3 : 2)
    }

    var body: some View {
        GeometryReader { outerGeo in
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

                // Start/Stop sits next to the style toggle instead of on its
                // own big centered row - combining them into one compact row
                // gives back roughly a full row of vertical space, which is
                // what was pushing the bottom two gauges' MIN/MAX off screen
                // without a scroll on a phone-sized viewport.
                // Grouped close together and centered, rather than pushed to
                // opposite edges by an expanding Spacer between them - the
                // two controls are used together (start live, then pick a
                // style), so the gap between THEM should be small; any
                // leftover space belongs at the outer edges instead.
                HStack(spacing: 14) {
                    Spacer(minLength: 0)

                    Button(action: session.isLive ? session.stopLive : session.startLive) {
                        Text(session.isLive ? "Stop Live" : "Start Live").bold()
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(session.isLive ? GETTheme.warningRed : GETTheme.amber)
                            .foregroundColor(.black)
                            .cornerRadius(8)
                    }

                    HStack(spacing: 8) {
                        Text("Gauge style:").foregroundColor(.gray).font(.system(size: 13))
                        Toggle(session.isDigitalStyle ? "Digital" : "Needle", isOn: $session.isDigitalStyle)
                            .toggleStyle(.button)
                            .tint(GETTheme.amber)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .background(GETTheme.panelBackground)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(GETTheme.border, lineWidth: 1))
                    .cornerRadius(6)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal)

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(session.slots) { slot in
                        GaugeSlotCardView(
                            slot: slot, session: session, isDigitalStyle: session.isDigitalStyle,
                            // Only capped in landscape - portrait keeps its
                            // existing natural (uncapped) square sizing,
                            // which was already fine there.
                            compactDialHeight: isLandscapeCompact ? landscapeDialHeight(viewportHeight: outerGeo.size.height) : nil
                        )
                    }
                }
                .padding(.horizontal)

                if let error = session.lastError {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(GETTheme.warningRed)
                        .padding(.horizontal)
                }
            }
            .padding(.bottom, 24)
        }
        }
        .background(GETTheme.background.ignoresSafeArea())
        .navigationTitle("Gauges")
        .navigationBarTitleDisplayMode(.inline)
        .withTopLogo()
        .onDisappear {
            // Navigating away no longer means "the user tapped Stop Live" the
            // way it implicitly did when this was one long scrolling screen -
            // Gauges is now its own destination the user can leave mid-poll.
            // Stop here so a live cycle can't keep running in the background
            // and racing the next thing they open (Logging/Flash already
            // guard against this via isHslActive, but this closes the gap
            // sooner instead of relying on that alone).
            session.stopLive()
        }
    }

    /// How tall to force each gauge's dial in landscape so 2 rows of 3
    /// actually fit the real viewport instead of each dial claiming a full
    /// column-width-tall square (see the `columns` comment above). Rough
    /// budget, not pixel-perfect: ~90pt for the demo banner + start/stop row
    /// above the grid, ~40pt per tile for its MIN/MAX row + "tap to change"
    /// hint + padding below the dial, 12pt of row spacing between the 2 rows.
    /// On a genuinely short viewport this can still floor out at 70pt rather
    /// than shrink the dial to something illegibly small - at that point the
    /// honest answer is that a short scroll is better than an unreadable
    /// gauge, not that every device can fit six full dials with zero scroll.
    private func landscapeDialHeight(viewportHeight: CGFloat) -> CGFloat {
        let chromeAboveGrid: CGFloat = session.isDemoMode ? 130 : 90
        let rows: CGFloat = ceil(CGFloat(session.slots.count) / 3.0)
        let reservedPerTile: CGFloat = 40
        let available = max(viewportHeight - chromeAboveGrid, 160)
        let perRow = (available - (rows - 1) * 12) / rows
        return max(perRow - reservedPerTile, 70)
    }
}
