import Presentation
import SwiftUI

/// How the archive under way is doing, and how the last one ended — a strip at the foot of the window's content, there
/// with or without a list. Nothing while there is nothing to tell.
struct CompressionStrip: View {
    let compression: FileCompression

    var body: some View {
        switch compression.phase {
        case .idle:
            EmptyView()

        case .running(let archiveName, let percent):
            strip {
                ProgressView(value: Double(percent), total: 100)
                    .controlSize(.small)
                    .frame(width: 80)
                Text("Compressing into “\(archiveName)”…")
                    .truncationMode(.middle)
            } trailing: {
                Button("Cancel") { compression.stop() }
            }

        case .finished(let archiveName, let changedNames, let leftOut):
            strip {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compressed into “\(archiveName)”")
                        .truncationMode(.middle)
                    if changedNames > 0 {
                        Text("\(changedNames) name(s) aren't allowed on Windows. In the zip they are spelled with _.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                    }
                    if leftOut > 0 {
                        Text("\(leftOut) socket, pipe or device file(s) have nothing in them, and aren't in the zip.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                    }
                }
            } trailing: {
                Button("Show in Finder") { compression.revealArchive() }
                dismissButton
            }

        case .failed(let archiveName, let path, let reason):
            strip(tint: .yellow) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Couldn't compress into “\(archiveName)”")
                        .truncationMode(.middle)
                    // What couldn't be read or written, and why.
                    Text(verbatim: [path, reason.text].compactMap(\.self).joined(separator: " — "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(3)
                }
            } trailing: {
                dismissButton
            }
        }
    }

    private func strip(tint: Color = .gray, @ViewBuilder leading: () -> some View,
                       @ViewBuilder trailing: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                leading()
                Spacer(minLength: 8)
                trailing()
                    .fixedSize()
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tint.opacity(0.12))
        }
    }

    private var dismissButton: some View {
        Button { compression.dismiss() } label: {
            Image(systemName: "xmark")
        }
        .buttonStyle(.borderless)
        .help("Dismiss")
        .accessibilityLabel(Text("Dismiss"))
    }
}
