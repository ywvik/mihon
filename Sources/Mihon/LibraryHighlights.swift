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

struct ReadingShelf: View {
    let model: LibraryModel
    let items: [Chapter]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { model.shelf = .current } label: {
                HStack(spacing: 6) {
                    Text("Continue Reading").font(.title3.bold())
                    Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.tertiary)
                }
            }.buttonStyle(.plain).padding(.horizontal, 18)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        ContinueCard(model: model, item: item)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            Divider().padding(.horizontal, 18).padding(.top, 2)
            if model.matchingSeries.isEmpty {
                Text("All Manga").font(.title3.bold()).padding(.horizontal, 18)
            }
        }.padding(.top, 12)
    }
}

private struct ContinueCard: View {
    let model: LibraryModel
    let item: Chapter
    @State private var hovered = false

    var body: some View {
        Button { model.open(item.id) } label: {
            HStack(spacing: 12) {
                MangaCover(model: model, item: item).frame(width: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.series.isEmpty ? item.title : item.series)
                        .font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !item.series.isEmpty {
                        Text(item.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                    Text("Page \(item.page + 1) of \(item.count)")
                        .font(.caption2).foregroundStyle(.secondary)
                }.frame(width: 162, height: 82, alignment: .leading)
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.045))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.primary.opacity(hovered ? 0.14 : 0.08), lineWidth: 0.5)
            }
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("Continue \(item.title)")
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
