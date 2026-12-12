import SwiftUI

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
                    "No saved logs yet. Use \u{201C}Export CSV\u{201D} in the Standard Logger after a run to save one here.",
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
                .filter { $0.lastPathComponent.hasPrefix("GETMobile_DIDLog_") && $0.pathExtension.lowercased() == "csv" }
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
private struct LogDetailView: View {
    let file: SavedLogFile

    @State private var header: [String] = []
    @State private var rows: [[String]] = []
    @State private var loadError: String?
    @State private var showDeleteConfirm = false
    @Environment(\.dismiss) private var dismiss

    private let columnWidth: CGFloat = 92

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
                    Divider()
                    table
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
        ScrollView(.horizontal) {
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
    }

    private func tableRow(_ cells: [String], isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(cells.indices, id: \.self) { i in
                Text(cells[i].isEmpty ? "--" : cells[i])
                    .font(.system(size: 11, weight: isHeader ? .bold : .regular, design: .monospaced))
                    .foregroundColor(isHeader ? GETTheme.amber : (cells[i].isEmpty ? .gray : GETTheme.valueWhite))
                    .lineLimit(1)
                    .frame(width: columnWidth, alignment: .leading)
                    .padding(.vertical, 5)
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
