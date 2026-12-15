import SwiftUI

struct WelcomeView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                Text("Welcome to Mihon").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Drop manga into this window or choose a source.").foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                WelcomeRow(title: "Add Manga", subtitle: "Open a comic, PDF or folder",
                           symbol: "folder.fill", tint: .blue, shortcut: "⌘O") { model.choose() }
                Divider().padding(.leading, 62)
                WelcomeRow(title: "Extensions", subtitle: "Find sources and manage repositories",
                           symbol: "puzzlepiece.extension.fill", tint: .indigo, shortcut: "⇧⌘E") {
                    model.openExtensions()
                }
                Divider().padding(.leading, 62)
                WelcomeRow(title: "Open a Catalog", subtitle: "Browse OPDS or download a book",
                           symbol: "globe", tint: .teal, shortcut: "") { model.shelf = .browse }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .liquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Button { model.showHelp = true } label: { Label("Keyboard Shortcuts", systemImage: "keyboard") }
                .buttonStyle(.link)
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(colors: [.accentColor.opacity(0.09), .clear], center: .init(x: 0.5, y: 0.34),
                           startRadius: 0, endRadius: 360)
        }
    }
}

private struct WelcomeRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let shortcut: String
    let perform: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).foregroundStyle(.secondary).font(.callout)
                }
                Spacer(minLength: 0)
                if !shortcut.isEmpty {
                    Text(shortcut).foregroundStyle(.secondary).font(.callout.monospaced())
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 13)
            .background(hovered ? Color.primary.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

extension View {
    func bookCover(radius: CGFloat = 10) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
    }
}
