import SwiftUI
import UIKit

/// What a multi-chat export contains, for its preview.
struct ExportSummary {
    var format: String = ""
    var sessionCount: Int = 0
    var totalMessages: Int = 0
    var attachmentCount: Int = 0
    var earliest: Date? = nil
    var latest: Date? = nil
    var fileSizeBytes: Int64 = 0
}

/// The start of an export, for showing on screen.
enum ExportPreviewText {
    /// Up to `limit` characters (then "\n\n…"), read without loading the whole
    /// file. A read that stops inside a character is shortened to the last
    /// whole one, or decoded leniently. Empty when the file can't be read.
    static func read(_ url: URL, limit: Int = 10_000) -> String {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { return "" }
        let data = handle.readData(ofLength: limit * 4)
        handle.closeFile()
        var text = String(data: data, encoding: .utf8)
        if text == nil, data.count > 3 {
            text = (1...3).lazy.compactMap { String(data: data.dropLast($0), encoding: .utf8) }.first
        }
        let decoded = text ?? String(decoding: data, as: UTF8.self)
        return decoded.count > limit ? String(decoded.prefix(limit)) + "\n\n…" : decoded
    }

    /// "2 KB" and the like, from the file's size on disk.
    static func size(of url: URL?) -> String? {
        guard let url, let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64 else { return nil }
        return byteCount(size)
    }

    static func byteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

/// Shows an export before it is shared or saved: its text for one chat, a
/// summary for several.
struct ExportPreviewSheet: View {
    /// What is shared and saved, usually a zip.
    let fileURL: URL?
    /// The text to show when the shared file can't be read as text (a zip
    /// never decodes); otherwise the shared file itself is shown.
    var previewURL: URL? = nil
    let summary: ExportSummary?

    @Environment(\.dismiss) private var dismiss
    @State private var showShareSheet = false
    @State private var showFilePicker = false
    @State private var copied = false
    @State private var previewText = ""
    @State private var fileSize = ""
    @State private var isLoadingPreview = true

    private var textURL: URL? { previewURL ?? fileURL }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                content
                Divider()
                // The size of the file being shared, not of the preview text.
                if !fileSize.isEmpty {
                    Text(fileSize).senkoType(.caption).foregroundStyle(SenkoColor.secondary).padding(.top, SenkoSpace.s6)
                }
                actions
                    .padding(.vertical, 12)
                    .background(SenkoColor.paper)
            }
            .navigationTitle(AppLocalized("Export Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .senkoSheetClose("Done", accessibilityID: "export.preview.done") { dismiss() }
            .sheet(isPresented: $showShareSheet) { if let fileURL { ShareSheet(url: fileURL) } }
            .sheet(isPresented: $showFilePicker) { if let fileURL { DocumentExportPicker(url: fileURL) } }
            .task { await load() }
        }
    }

    @ViewBuilder private var content: some View {
        if let summary {
            ExportSummaryList(summary: summary)
        } else if isLoadingPreview {
            Spacer()
            SenkoSpinner()
            Spacer()
        } else {
            ScrollView {
                Text(previewText)
                    // style: exception (Document and canvas content: the exported chat text, shown as written in monospace)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(SenkoColor.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .textSelection(.enabled)
            }
            .background(SenkoColor.surface)
        }
    }

    private var actions: some View {
        HStack(spacing: 0) {
            // Copy needs readable text, which a zip never is.
            if summary == nil, textURL?.pathExtension.lowercased() != "zip" {
                action(icon: "doc.on.doc", label: copied ? AppLocalized("Copied") : AppLocalized("Copy"), perform: copy)
            }
            action(icon: "square.and.arrow.up", label: AppLocalized("Share")) { showShareSheet = true }
            action(icon: "folder", label: AppLocalized("Save to Files")) { showFilePicker = true }
        }
    }

    private func copy() {
        if let textURL, let text = try? String(contentsOf: textURL, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func load() async {
        if let size = ExportPreviewText.size(of: fileURL) { fileSize = size }
        guard summary == nil, let textURL else {
            isLoadingPreview = false
            return
        }
        let text = await Task.detached(priority: .utility) { ExportPreviewText.read(textURL) }.value
        previewText = text
        isLoadingPreview = false
    }

    private func action(icon: String, label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: SenkoSpace.s4) {
                Image(systemName: icon).senkoIcon(SenkoIconSize.control)
                Text(label).senkoType(.micro)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Format, chats, messages, time range, attachments and size of a multi-chat export.
private struct ExportSummaryList: View {
    let summary: ExportSummary

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                row(AppLocalized("Format"), summary.format)
                row(AppLocalized("Sessions"), "\(summary.sessionCount)")
                row(AppLocalized("Messages"), "\(summary.totalMessages)")
                row(AppLocalized("Time range"), timeRange)
                row(AppLocalized("Attachments"), "\(summary.attachmentCount)")
                row(AppLocalized("Estimated size"), ExportPreviewText.byteCount(summary.fileSizeBytes))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(SenkoColor.surface)
    }

    private var timeRange: String {
        guard let earliest = summary.earliest, let latest = summary.latest else { return "—" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "\(formatter.string(from: earliest)) ~ \(formatter.string(from: latest))"
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).senkoType(.body).foregroundStyle(SenkoColor.secondary)
            Spacer(minLength: 12)
            Text(value).senkoType(.body).foregroundStyle(SenkoColor.ink).multilineTextAlignment(.trailing)
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        // A cleaned-up URL keeps ShareKit's type lookup from asserting on Mac Catalyst.
        UIActivityViewController(activityItems: [SenkoShareSheet.sanitizedShareURL(url) ?? url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct DocumentExportPicker: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url])
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
