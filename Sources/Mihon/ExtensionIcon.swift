import SwiftUI

struct ExtensionIcon: View {
    let package: String
    let api: ExtensionAPI
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.1)
                Image(systemName: "puzzlepiece.extension").font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: 34, height: 34)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityHidden(true)
        .task(id: package) {
            image = nil
            if let data = try? await api.icon(package), !Task.isCancelled {
                image = NSImage(data: data)
            }
        }
    }
}
