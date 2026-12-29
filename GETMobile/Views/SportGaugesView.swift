import SwiftUI

/// Landscape sport dashboard: two large swoosh dials flanking four curved bars.
/// Slot 2 is the left dial, slot 3 the right; tap any gauge to change it.
struct SportGaugesView: View {
    @ObservedObject var session: GaugeSessionViewModel
    @State private var editing: GaugeSlot?
    @State private var edited: GaugeSlot?

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 6) {
                topBar
                if session.slots.count >= 6 {
                    HStack(spacing: 8) {
                        tile(1, style: .leftDial).frame(width: geo.size.width * 0.34)
                        VStack(spacing: 4) {
                            ForEach([0, 3, 4, 5], id: \.self) { tile($0, style: .bar) }
                        }
                        tile(2, style: .rightDial).frame(width: geo.size.width * 0.34)
                    }
                }
                if let error = session.lastError {
                    Text(error).font(.caption2).foregroundColor(GETTheme.warningRed).lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(
            RadialGradient(colors: [Color(red: 0.16, green: 0.02, blue: 0.04), .black],
                           center: .bottom, startRadius: 0, endRadius: 500)
                .ignoresSafeArea()
        )
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { AppDelegate.lock(.landscape) }
        .onDisappear { AppDelegate.lock(nil) }
        .sheet(item: $editing, onDismiss: {
            if let edited { session.endGaugeSelection(edited) }
        }) { slot in
            VariablePickerView(slot: slot) { editing = nil }
        }
    }

    private var topBar: some View {
        HStack {
            Button("Exit Sport") { session.style = .digital }
                .foregroundColor(.gray)
            Spacer()
            Text("SQ5")
                .font(.system(size: 24, weight: .heavy).italic())
                .tracking(3)
                .foregroundColor(.white)
            if session.isDemoMode {
                Text("DEMO").font(.caption.bold()).foregroundColor(GETTheme.amber)
            }
            Spacer()
            Button(session.isLive ? "Stop Live" : "Start Live") {
                if session.isLive { session.stopLive() } else { session.startLive() }
            }
            .foregroundColor(GETTheme.warningRed)
        }
        .font(.system(size: 14, weight: .semibold))
    }

    private func tile(_ index: Int, style: SportTile.Style) -> some View {
        let slot = session.slots[index]
        return SportTile(slot: slot, style: style)
            .contentShape(Rectangle())
            .onTapGesture {
                session.beginGaugeSelection()
                edited = slot
                editing = slot
            }
    }
}

private struct SportTile: View {
    enum Style { case leftDial, rightDial, bar }
    @ObservedObject var slot: GaugeSlot
    let style: Style

    private static let red = Color(red: 0.92, green: 0.04, blue: 0.12)
    private var glow: LinearGradient {
        LinearGradient(colors: [Self.red.opacity(0.35), Self.red, .white],
                       startPoint: .bottomLeading, endPoint: .topTrailing)
    }

    private var fraction: CGFloat {
        guard slot.numericValue.isFinite else { return 0 }
        let f = (slot.numericValue - slot.gaugeMin) / (slot.gaugeMax - slot.gaugeMin)
        return CGFloat(min(max(f, 0), 1))
    }

    private var valueText: String {
        let v = slot.numericValue
        guard v.isFinite else { return "--" }
        return String(format: abs(v) >= 100 ? "%.0f" : "%.1f", v)
    }

    private var name: String { slot.gaugeLabel.isEmpty ? "Tap to select" : slot.gaugeLabel }

    var body: some View {
        Group {
            if style == .bar { bar } else { dial }
        }
        .animation(.easeOut(duration: 0.25), value: fraction)
    }

    private var dial: some View {
        let flip: CGFloat = style == .rightDial ? -1 : 1
        return ZStack {
            Swoosh(fraction: 1).fill(Color(white: 0.14)).scaleEffect(x: flip)
            Swoosh(fraction: fraction).fill(glow)
                .shadow(color: Self.red.opacity(0.8), radius: 8)
                .scaleEffect(x: flip)
            VStack(spacing: 0) {
                Text(valueText)
                    .font(.system(size: 46, weight: .light).italic().monospacedDigit())
                    .foregroundColor(.white)
                    .minimumScaleFactor(0.5).lineLimit(1)
                Text(slot.gaugeUnit).font(.caption).foregroundColor(.gray)
                Text(name).font(.subheadline.bold()).foregroundColor(.white)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(slot.observedMax.isFinite ? String(format: "max %.1f", slot.observedMax) : " ")
                    .font(.caption2).foregroundColor(.gray)
            }
            .padding(.horizontal, 34)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var bar: some View {
        VStack(spacing: 1) {
            HStack(alignment: .lastTextBaseline) {
                Text(name).font(.caption).foregroundColor(.gray).lineLimit(1)
                Spacer()
                Text(valueText)
                    .font(.system(size: 22, weight: .medium).italic().monospacedDigit())
                    .foregroundColor(.white)
                Text(slot.gaugeUnit).font(.caption2).foregroundColor(.gray)
            }
            ZStack {
                Sweep().stroke(Color(white: 0.16), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                Sweep().trim(from: 0, to: fraction)
                    .stroke(glow, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            .frame(height: 16)
        }
        .frame(maxHeight: .infinity)
    }
}

/// Curved ribbon from 7 o'clock to 2 o'clock that thickens as it rises.
private struct Swoosh: Shape {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let outer = min(rect.width, rect.height) / 2 - 4
        func point(_ t: CGFloat, _ radius: CGFloat) -> CGPoint {
            let a = (120 + 210 * t) * .pi / 180
            return CGPoint(x: rect.midX + radius * cos(a), y: rect.midY + radius * sin(a))
        }
        let steps = (0...60).map { fraction * CGFloat($0) / 60 }
        var path = Path()
        guard fraction > 0 else { return path }
        let outside: [CGPoint] = steps.map { point($0, outer) }
        let inside: [CGPoint] = steps.reversed().map { point($0, outer - 4 - outer * 0.2 * $0) }
        path.addLines(outside + inside)
        path.closeSubpath()
        return path
    }
}

private struct Sweep: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 3, y: rect.maxY - 3))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - 3, y: 4),
                          control: CGPoint(x: rect.width * 0.35, y: 2))
        return path
    }
}
