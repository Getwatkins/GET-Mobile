import SwiftUI
import Charts

/// Small, standard SwiftUI helper (not present elsewhere in this codebase)
/// for applying a modifier only conditionally, used below to hide the Y
/// axis specifically when multiple channels are plotted and its 0-1 scale
/// wouldn't mean anything.
private extension View {
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition { transform(self) } else { self }
    }
}

/// One saved CSV on disk - metadata only, read from the file system rather
/// than from any live DidLoggerSession state, since the whole point is to
/// browse logs from *past* sessions (including ones from a previous app
/// launch), not just the one currently running.
private struct SavedLogFile: Identifiable {
    let url: URL
    let name: String
    let modified: Date
    let sizeBytes: Int

    var id: URL { url }

    var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }
}

/// Lists every CSV the Standard Logger has exported (DidLoggerSession.exportCSV
/// now writes into Documents instead of the OS's temp directory specifically
/// so this list has something durable to find). Doesn't touch the ECU at all -
/// works fully offline, with no transport/connection required.
struct LogViewerView: View {
    @State private var files: [SavedLogFile] = []
    @State private var loadError: String?

    var body: some View {
        Group {
            if let loadError {
                centeredMessage(loadError, systemImage: "exclamationmark.triangle")
            } else if files.isEmpty {
                centeredMessage(
                    "No saved logs yet. Use \u{201C}Export CSV\u{201D} in the Standard or HSL Logger after a run to save one here.",
                    systemImage: "doc.text.magnifyingglass"
                )
            } else {
                List {
                    ForEach(files) { file in
                        NavigationLink {
                            LogDetailView(file: file)
                        } label: {
                            row(for: file)
                        }
                    }
                    .onDelete(perform: delete)
                }
                .listStyle(.plain)
            }
        }
        .background(GETTheme.background.ignoresSafeArea())
        .navigationTitle("Saved Logs")
        .navigationBarTitleDisplayMode(.inline)
        .withTopLogo()
        .toolbar {
            if !files.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func row(for file: SavedLogFile) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(file.name)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(GETTheme.valueWhite)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack {
                Text(file.modified.formatted(date: .abbreviated, time: .shortened))
                Spacer()
                Text(file.sizeDescription)
            }
            .font(.system(size: 11))
            .foregroundColor(.gray)
        }
        .padding(.vertical, 2)
        .listRowBackground(GETTheme.panelBackground)
    }

    private func centeredMessage(_ text: String, systemImage: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage).font(.system(size: 36)).foregroundColor(.gray)
            Text(text)
                .font(.system(size: 14))
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reload() {
        do {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let urls = try FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles]
            )
            files = urls
                .filter { ($0.lastPathComponent.hasPrefix("GETMobile_DIDLog_") || $0.lastPathComponent.hasPrefix("GETMobile_HSL_")) && $0.pathExtension.lowercased() == "csv" }
                .compactMap { url -> SavedLogFile? in
                    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                    return SavedLogFile(
                        url: url,
                        name: url.lastPathComponent,
                        modified: values?.contentModificationDate ?? .distantPast,
                        sizeBytes: values?.fileSize ?? 0
                    )
                }
                .sorted { $0.modified > $1.modified }
            loadError = nil
        } catch {
            loadError = "Couldn't read saved logs: \(error.localizedDescription)"
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            try? FileManager.default.removeItem(at: files[index].url)
        }
        files.remove(atOffsets: offsets)
    }
}

/// One saved CSV, rendered as a scrollable table. Parsing is a plain
/// comma split with quote-awareness matching exactly what
/// DidLoggerSession.exportCSV's own csvEscape produces (fields are only
/// ever quoted when they contain a comma, quote, or newline) - not a
/// general-purpose RFC 4180 parser, just the inverse of our own writer.
/// One parsed row, re-shaped for charting: elapsed seconds (the CSV's own
/// "Elapsed (s)" column - already numeric and monotonic, unlike the ISO8601
/// Time column) plus every channel's value by name, where present. A row
/// with a blank cell for a channel just omits that key, the same way a
/// missing reading already means "no point plotted there" in the live
/// chart (DidLoggerView) this mirrors.
private struct LogSamplePoint {
    let elapsed: Double
    let values: [String: Double]
}

private struct LogDetailView: View {
    let file: SavedLogFile

    private enum DetailMode: String, CaseIterable { case table = "Table", graph = "Graph" }

    @State private var header: [String] = []
    @State private var rows: [[String]] = []
    @State private var points: [LogSamplePoint] = []
    @State private var channelNames: [String] = []
    /// Ordered, not a Set, so each channel keeps the same color for as long
    /// as it stays selected regardless of what else gets toggled around it -
    /// an unordered Set would reshuffle colors on every selection change.
    @State private var selectedChannels: [String] = []
    /// "Time" is a sentinel meaning "use the Elapsed (s) column", exactly
    /// like DataZap's own X-axis selector: anything selectable as a Y
    /// channel is equally selectable as X, for plotting one channel against
    /// another (e.g. a channel against RPM) instead of against time.
    @State private var xAxisChannel: String = "Time"
    @State private var scrubX: Double?
    @State private var showChannelPicker = false
    @State private var mode: DetailMode = .table
    @State private var loadError: String?
    @State private var showDeleteConfirm = false
    @Environment(\.dismiss) private var dismiss
    /// `.compact` on an iPhone means "short vertically" - i.e. landscape.
    /// Driven by the environment rather than UIScreen/UIDevice so it tracks
    /// rotation automatically and SwiftUI re-lays-out the graph for it.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var isLandscape: Bool { verticalSizeClass == .compact }

    /// Pinch-to-zoom for the table: `committedZoom` persists between
    /// gestures, `gestureZoom` is the in-progress pinch delta since the
    /// last one ended - the standard SwiftUI pattern for a gesture whose
    /// effect should accumulate rather than reset to 1x every time a new
    /// pinch starts. Clamped to 0.5x-3x so cells can't shrink to nothing or
    /// grow enough to make a single row wider than the screen is useful.
    @State private var committedZoom: CGFloat = 1.0
    @GestureState private var gestureZoom: CGFloat = 1.0
    private var effectiveZoom: CGFloat { committedZoom * gestureZoom }
    private let baseColumnWidth: CGFloat = 92
    private let baseCellFontSize: CGFloat = 11
    private var columnWidth: CGFloat { baseColumnWidth * effectiveZoom }
    private let maxSelectedChannels = 4

    /// Pinch-to-zoom for the GRAPH - separate state from the table's zoom
    /// above, since this one narrows the chart's X-axis domain rather than
    /// scaling cell size. Same accumulating committed+gesture pattern.
    /// 1.0 = fully zoomed out (the whole X range); higher = a narrower
    /// visible window. Floored at 1.0 (can't zoom out past the full range)
    /// and capped at 40x so the visible window can't collapse to nothing.
    @State private var committedGraphZoom: CGFloat = 1.0
    @GestureState private var gestureGraphZoom: CGFloat = 1.0
    private var effectiveGraphZoom: CGFloat { committedGraphZoom * gestureGraphZoom }

    /// The full X extent of whatever's currently plotted, under the
    /// current xAxisChannel - recomputed from `points` rather than cached,
    /// since it has to change whenever xAxisChannel or the channel
    /// selection changes (a non-time channel's range is nothing like
    /// elapsed seconds).
    private var fullXRange: ClosedRange<Double>? {
        let xs = points.compactMap { xValue(for: $0) }
        guard let lo = xs.min(), let hi = xs.max(), hi > lo else { return nil }
        return lo...hi
    }

    /// The chart's actual visible domain once zoom is applied: a window of
    /// `fullWidth / effectiveGraphZoom`, centered on wherever's currently
    /// scrubbed (so zooming in happens around the point of interest rather
    /// than always snapping back to the middle), or the full range's own
    /// center if nothing's been scrubbed yet. Clamped back inside the full
    /// range at the edges rather than letting the window run past the data.
    private var visibleXRange: ClosedRange<Double>? {
        guard let full = fullXRange else { return nil }
        guard effectiveGraphZoom > 1.01 else { return full }
        let fullWidth = full.upperBound - full.lowerBound
        let windowWidth = fullWidth / effectiveGraphZoom
        let center = scrubX ?? (full.lowerBound + fullWidth / 2)
        var lo = center - windowWidth / 2
        var hi = center + windowWidth / 2
        if lo < full.lowerBound { hi += full.lowerBound - lo; lo = full.lowerBound }
        if hi > full.upperBound { lo -= hi - full.upperBound; hi = full.upperBound }
        return max(lo, full.lowerBound)...min(hi, full.upperBound)
    }
    private let seriesColors: [Color] = [GETTheme.amber, .cyan, .green, .pink]

    var body: some View {
        Group {
            if let loadError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 32)).foregroundColor(.gray)
                    Text(loadError).font(.system(size: 13)).foregroundColor(.gray).multilineTextAlignment(.center).padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    summary
                    if !channelNames.isEmpty {
                        Picker("View", selection: $mode) {
                            ForEach(DetailMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }
                    Divider()
                    if mode == .table || channelNames.isEmpty {
                        table
                    } else {
                        graph
                    }
                }
            }
        }
        .background(GETTheme.background.ignoresSafeArea())
        .navigationTitle(file.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 16) {
                    ShareLink(item: file.url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
        .confirmationDialog("Delete this log?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                try? FileManager.default.removeItem(at: file.url)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear(perform: load)
        .sheet(isPresented: $showChannelPicker) {
            NavigationStack {
                List(channelNames, id: \.self) { name in
                    Button {
                        toggleChannel(name)
                    } label: {
                        HStack {
                            Text(name).foregroundColor(GETTheme.valueWhite)
                            Spacer()
                            if selectedChannels.contains(name) {
                                Image(systemName: "checkmark").foregroundColor(GETTheme.amber)
                            }
                        }
                    }
                    .disabled(!selectedChannels.contains(name) && selectedChannels.count >= maxSelectedChannels)
                }
                .navigationTitle("Channels (up to \(maxSelectedChannels))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showChannelPicker = false }
                    }
                }
            }
        }
    }

    private var summary: some View {
        HStack {
            Label("\(rows.count) rows", systemImage: "list.bullet")
            Spacer()
            Label("\(max(header.count - 2, 0)) channels", systemImage: "waveform.path.ecg")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundColor(.gray)
        .padding(10)
    }

    private var table: some View {
        let pinch = MagnificationGesture()
            .updating($gestureZoom) { value, state, _ in state = value }
            .onEnded { value in
                committedZoom = min(max(committedZoom * value, 0.5), 3.0)
            }
        let resetZoom = TapGesture(count: 2).onEnded { committedZoom = 1.0 }

        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                tableRow(header, isHeader: true)
                Divider()
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows.indices, id: \.self) { i in
                            tableRow(rows[i], isHeader: false)
                            Divider().opacity(0.3)
                        }
                    }
                }
            }
        }
        .gesture(pinch)
        .gesture(resetZoom)
    }

    private var graph: some View {
        Group {
            if isLandscape {
                landscapeGraph
            } else {
                portraitGraph
            }
        }
    }

    /// Portrait: unchanged from before - stacked top to bottom, wrapped in
    /// a ScrollView as a safety net for unusually tall chrome (long channel
    /// names, Dynamic Type, etc.), since there's normally plenty of height
    /// to spare in this orientation.
    private var portraitGraph: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                graphControls

                if selectedChannels.isEmpty {
                    Text("Pick at least one channel to plot.")
                        .font(.system(size: 13))
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    if selectedChannels.count > 1 {
                        Text("Multiple channels: each is scaled 0-1 here to compare shape - the readout below still shows real values.")
                            .font(.system(size: 10))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 10)
                    }

                    chartView(showLegend: true, flexibleHeight: false)

                    if effectiveGraphZoom > 1.01 {
                        Text("Zoomed - double-tap the chart to reset.")
                            .font(.system(size: 10))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 10)
                    }

                    readout
                }
            }
            .padding(.top, 8)
        }
        .onChange(of: xAxisChannel) { _ in
            committedGraphZoom = 1.0
            scrubX = nil
        }
        .onChange(of: selectedChannels) { _ in
            committedGraphZoom = 1.0
        }
    }

    /// Landscape: this is the fix. The old layout just stacked controls,
    /// chart, legend and readout chips vertically and hoped they fit a
    /// landscape phone's much shorter height - they didn't, so the readout
    /// (the actual values) ended up needing a scroll to reach. Instead,
    /// this puts the chart on the left and a narrow legend+readout column
    /// on the right, and sizes everything with maxHeight: .infinity instead
    /// of a ScrollView, so the whole thing is laid out to fit the screen
    /// height exactly rather than overflowing it.
    private var landscapeGraph: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                graphControls

                if selectedChannels.isEmpty {
                    Text("Pick at least one channel to plot.")
                        .font(.system(size: 13))
                        .foregroundColor(.gray)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Chart's own built-in legend is hidden here (it costs
                    // vertical space the short screen doesn't have) in favor
                    // of the compact one in the side column.
                    chartView(showLegend: false, flexibleHeight: true)

                    if effectiveGraphZoom > 1.01 {
                        Text("Zoomed - double-tap to reset.")
                            .font(.system(size: 9))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 10)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !selectedChannels.isEmpty {
                // A ScrollView here is a safety net, not the normal path:
                // with up to 4 channels the compact rows below are sized to
                // fit a landscape phone's height without scrolling, but an
                // extreme case (smallest phone, largest Dynamic Type)
                // shouldn't be able to clip content outright.
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if selectedChannels.count > 1 {
                            compactLegend
                        }
                        compactReadout
                    }
                }
                .frame(width: 150)
            }
        }
        .padding(.top, 4)
        .onChange(of: xAxisChannel) { _ in
            committedGraphZoom = 1.0
            scrubX = nil
        }
        .onChange(of: selectedChannels) { _ in
            committedGraphZoom = 1.0
        }
    }

    private var graphControls: some View {
        HStack {
            Button {
                showChannelPicker = true
            } label: {
                Label("\(selectedChannels.count) channel\(selectedChannels.count == 1 ? "" : "s")", systemImage: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .semibold))
            }

            Spacer()

            HStack(spacing: 6) {
                Text("X axis:").font(.system(size: 12)).foregroundColor(.gray)
                Picker("X axis", selection: $xAxisChannel) {
                    Text("Time").tag("Time")
                    ForEach(channelNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.menu)
            }
        }
        .padding(.horizontal, 10)
    }

    /// The Chart itself plus every gesture/scale modifier it needs -
    /// shared between portrait and landscape so the two layouts can't
    /// silently drift apart on scrub/zoom/scaling behavior. `showLegend`
    /// toggles the chart's own built-in legend (on in portrait, off in
    /// landscape where `compactLegend` replaces it); `flexibleHeight`
    /// toggles between the old fixed 220pt (portrait) and filling whatever
    /// vertical space is available (landscape).
    @ViewBuilder
    private func chartView(showLegend: Bool, flexibleHeight: Bool) -> some View {
        Chart {
            ForEach(selectedChannels, id: \.self) { channel in
                ForEach(points.indices, id: \.self) { i in
                    let point = points[i]
                    if let x = xValue(for: point), let y = plotValue(point, channel: channel) {
                        LineMark(
                            x: .value(xAxisChannel, x),
                            y: .value(channel, y)
                        )
                        .foregroundStyle(by: .value("Channel", channel))
                    }
                }
            }
            if let scrubX, let nearest = nearestPoint(to: scrubX), let nx = xValue(for: nearest) {
                RuleMark(x: .value(xAxisChannel, nx))
                    .foregroundStyle(.gray.opacity(0.5))
            }
        }
        .chartForegroundStyleScale(domain: selectedChannels, range: Array(seriesColors.prefix(selectedChannels.count)))
        .if(showLegend) { chart in
            chart.chartLegend(position: .top, alignment: .leading)
        }
        .if(!showLegend) { chart in
            chart.chartLegend(.hidden)
        }
        .if(selectedChannels.count > 1) { chart in
            chart.chartYAxis(.hidden)
        }
        .if(visibleXRange != nil) { chart in
            chart.chartXScale(domain: visibleXRange!)
        }
        .if(flexibleHeight) { chart in
            chart.frame(maxHeight: .infinity)
        }
        .if(!flexibleHeight) { chart in
            chart.frame(height: 220)
        }
        .padding(.horizontal, 6)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let originX = geo[proxy.plotAreaFrame].origin.x
                                let x = value.location.x - originX
                                if let xv: Double = proxy.value(atX: x) {
                                    scrubX = xv
                                }
                            }
                    )
            }
        }
        // Two-finger pinch and the one-finger scrub drag above naturally
        // don't compete for the same touches, so this is simultaneous
        // rather than needing explicit priority.
        .simultaneousGesture(
            MagnificationGesture()
                .updating($gestureGraphZoom) { value, state, _ in state = value }
                .onEnded { value in
                    committedGraphZoom = min(max(committedGraphZoom * value, 1.0), 40.0)
                }
        )
        .simultaneousGesture(
            TapGesture(count: 2).onEnded { committedGraphZoom = 1.0 }
        )
    }

    /// Landscape-only stand-in for the chart's built-in legend: same
    /// series-color dots, in a vertical list instead of a horizontal row,
    /// since a narrow side column has width to spare but not height.
    private var compactLegend: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(selectedChannels.enumerated()), id: \.offset) { index, channel in
                HStack(spacing: 5) {
                    Circle()
                        .fill(seriesColors[index % seriesColors.count])
                        .frame(width: 7, height: 7)
                    Text(channel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.gray)
                        .lineLimit(1)
                }
            }
        }
    }

    /// Landscape-only, narrower stand-in for `readout`: single column
    /// instead of a 2-up grid, smaller type, so up to 4 channels' values
    /// fit in a 150pt-wide side column without needing their own scroll.
    private var compactReadout: some View {
        Group {
            if let scrubX, let nearest = nearestPoint(to: scrubX) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(xAxisChannel == "Time" ? "t = \(formatted(nearest.elapsed))s" : "\(xAxisChannel) = \(formatted(nearest.values[xAxisChannel]))")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.gray)
                    ForEach(selectedChannels, id: \.self) { channel in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(channel).font(.system(size: 9, weight: .semibold)).foregroundColor(.gray).lineLimit(1)
                            Text(formatted(nearest.values[channel]))
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(GETTheme.panelBackground)
                        .cornerRadius(6)
                    }
                }
            } else {
                Text("Tap or drag the chart to inspect a point.")
                    .font(.system(size: 9))
                    .foregroundColor(.gray)
            }
        }
    }

    /// Real values (never the 0-1 normalized chart position) for whatever
    /// point is nearest the current scrub location - this is the "select a
    /// spot and see the value" behavior, independent of how many channels
    /// are plotted or what the X axis currently is.
    private var readout: some View {
        Group {
            if let scrubX, let nearest = nearestPoint(to: scrubX) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(xAxisChannel == "Time" ? "t = \(formatted(nearest.elapsed))s" : "\(xAxisChannel) = \(formatted(nearest.values[xAxisChannel]))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.gray)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: min(selectedChannels.count, 2)), spacing: 8) {
                        ForEach(selectedChannels, id: \.self) { channel in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(channel).font(.system(size: 11, weight: .semibold)).foregroundColor(.gray).lineLimit(1)
                                Text(formatted(nearest.values[channel]))
                                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(GETTheme.panelBackground)
                            .cornerRadius(6)
                        }
                    }
                }
                .padding(.horizontal, 10)
            } else {
                Text("Tap or drag the graph to inspect a point.")
                    .font(.system(size: 11))
                    .foregroundColor(.gray)
                    .padding(.horizontal, 10)
            }
        }
    }

    private func tableRow(_ cells: [String], isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(cells.indices, id: \.self) { i in
                Text(cells[i].isEmpty ? "--" : cells[i])
                    .font(.system(size: baseCellFontSize * effectiveZoom, weight: isHeader ? .bold : .regular, design: .monospaced))
                    .foregroundColor(isHeader ? GETTheme.amber : (cells[i].isEmpty ? .gray : GETTheme.valueWhite))
                    .lineLimit(1)
                    .frame(width: columnWidth, alignment: .leading)
                    .padding(.vertical, 5 * effectiveZoom)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: file.url), let text = String(data: data, encoding: .utf8) else {
            loadError = "Couldn't open this file."
            return
        }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let firstLine = lines.first else {
            loadError = "This log is empty."
            return
        }
        header = parseCSVLine(firstLine)
        rows = lines.dropFirst().map(parseCSVLine)

        // Columns 0 and 1 are always Time and Elapsed (s) - DidLoggerSession.exportCSV
        // writes them first, in that order, on every export. Everything after
        // that is a channel, selectable as either a Y series or the X axis.
        guard header.count >= 2 else { return }
        channelNames = Array(header.dropFirst(2))

        points = rows.compactMap { cells -> LogSamplePoint? in
            guard cells.count == header.count, let elapsed = Double(cells[1]) else { return nil }
            var values: [String: Double] = [:]
            for i in 2..<header.count where !cells[i].isEmpty {
                if let v = Double(cells[i]) { values[header[i]] = v }
            }
            return LogSamplePoint(elapsed: elapsed, values: values)
        }

        // Default to a couple of commonly-watched channels if present, so the
        // graph isn't empty on first open; otherwise just take the first one.
        let preferredDefaults = ["Engine Speed", "AFR", "Boost/Vacuum", "MAP"]
        let defaults = preferredDefaults.filter(channelNames.contains)
        selectedChannels = Array((defaults.isEmpty ? Array(channelNames.prefix(1)) : defaults).prefix(maxSelectedChannels))
    }

    /// The X value for one sample, under whatever `xAxisChannel` is
    /// currently chosen - elapsed seconds for the "Time" sentinel, or that
    /// channel's own reading for that row (nil if this row didn't have one,
    /// in which case the point is simply skipped, same as a missing Y value).
    private func xValue(for point: LogSamplePoint) -> Double? {
        xAxisChannel == "Time" ? point.elapsed : point.values[xAxisChannel]
    }

    /// Linear nearest-X-value search. Rows aren't necessarily sorted by X
    /// once the X axis is some channel other than time (RPM can rise and
    /// fall), so this can't assume monotonic order the way a pure time
    /// axis would allow - a full scan is simple and plenty fast for the
    /// sizes these logs actually reach (hundreds to a few thousand rows).
    private func nearestPoint(to x: Double) -> LogSamplePoint? {
        points.compactMap { p -> (LogSamplePoint, Double)? in
            guard let xv = xValue(for: p) else { return nil }
            return (p, abs(xv - x))
        }.min { $0.1 < $1.1 }?.0
    }

    /// Chart Y-position for one channel at one sample. With exactly one
    /// channel selected this is the real value (real axis, real scale).
    /// With more than one selected, each channel is independently min-max
    /// normalized to 0-1 so differing units/ranges (e.g. RPM next to AFR)
    /// don't flatten the smaller one - a shape-comparison view, not a
    /// literal one. The scrub readout below the chart always shows true
    /// values regardless, since that's what answers "what was this reading."
    private func plotValue(_ point: LogSamplePoint, channel: String) -> Double? {
        guard let raw = point.values[channel] else { return nil }
        guard selectedChannels.count > 1 else { return raw }
        let series = points.compactMap { $0.values[channel] }
        guard let lo = series.min(), let hi = series.max(), hi > lo else { return 0.5 }
        return (raw - lo) / (hi - lo)
    }

    private func toggleChannel(_ name: String) {
        if let idx = selectedChannels.firstIndex(of: name) {
            selectedChannels.remove(at: idx)
        } else if selectedChannels.count < maxSelectedChannels {
            selectedChannels.append(name)
        }
    }

    private func formatted(_ value: Double?) -> String {
        guard let value else { return "--" }
        return abs(value) >= 1000 ? String(format: "%.0f", value) : String(format: "%.2f", value)
    }

    private func parseCSVLine(_ line: String) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        var iterator = line.makeIterator()
        while let ch = iterator.next() {
            if inQuotes {
                if ch == "\"" {
                    inQuotes = false
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == "," {
                fields.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        fields.append(current)
        return fields
    }
}
