import SwiftUI

/// The empty-state drop target shown before anything has been dropped.
struct DropZoneView: View {
    let isTargeted: Bool
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isTargeted ? Color.accentColor : .secondary.opacity(0.5),
                        style: StrokeStyle(lineWidth: 2, dash: [9, 6])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.accentColor.opacity(isTargeted ? 0.12 : 0.04))
                    )

                VStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                    Text("Drag files or folders here")
                        .font(.headline)
                    Text("Dropping shows each name's status first;\nconversion runs only when you choose it")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
            }
            .animation(.easeInOut(duration: 0.15), value: isTargeted)

            Button(action: onOpen) {
                Label("Open…", systemImage: "folder")
            }
            .controlSize(.large)
        }
        .padding(20)
    }
}

#Preview {
    DropZoneView(isTargeted: false, onOpen: {})
        .frame(width: 460, height: 380)
}
