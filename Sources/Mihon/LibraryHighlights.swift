import SwiftUI

struct WelcomeView: View {
    @Bindable var model: LibraryModel

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 100, height: 100)
                Text("Welcome to Mihon").font(.system(size: 29, weight: .bold))
                Text("Drop manga into this window or choose a source.").foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                action("Add Manga", "Open a comic, PDF or folder", "folder.fill", .blue, "⌘O") { model.choose() }
                Divider().padding(.leading, 62)
                action("Extensions", "Find sources and manage repositories", "puzzlepiece.extension.fill", .indigo, "⇧⌘E") {
                    model.openExtensions()
                }
                Divider().padding(.leading, 62)
                action("Open a Catalog", "Browse OPDS or download a book", "globe", .teal, "") { model.shelf = .browse }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(.separator.opacity(0.55), lineWidth: 0.5) }
            Button { model.showHelp = true } label: { Label("Keyboard Shortcuts", systemImage: "keyboard") }
                .buttonStyle(.link)
        }
        .frame(maxWidth: 407)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(colors: [.accentColor.opacity(0.10), .clear], center: .init(x: 0.5, y: 0.34),
                           startRadius: 0, endRadius: 350)
        }
    }

    private func action(_ title: String, _ subtitle: String, _ symbol: String, _ tint: Color, _ shortcut: String,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 13) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(subtitle).foregroundStyle(.secondary).font(.callout)
                }
                Spacer(minLength: 0)
                Text(shortcut).foregroundStyle(.secondary).font(.callout)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 15).padding(.vertical, 13).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ReadingShelf: View {
    let model: LibraryModel
    let items: [Chapter]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { model.shelf = .current } label: {
                HStack(spacing: 6) {
                    Text("Continue Reading").font(.title2.bold())
                    Image(systemName: "chevron.right").font(.headline.weight(.bold)).foregroundStyle(.tertiary)
                }
            }.buttonStyle(.plain).padding(.horizontal, 24)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        Button { model.open(item.id) } label: {
                            HStack(spacing: 15) {
                                Cover(item: item).frame(width: 77).bookCover(radius: 5)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.series.isEmpty ? item.title : item.series).font(.headline).lineLimit(2)
                                    if !item.series.isEmpty {
                                        Text(item.title).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    ProgressView(value: item.progress).progressViewStyle(.linear).controlSize(.small)
                                    Text("Page \(item.page + 1) of \(item.count)").font(.caption).foregroundStyle(.secondary)
                                }.frame(width: 175, height: 94, alignment: .leading)
                                Image(systemName: "play.circle.fill").font(.title).foregroundStyle(.tint)
                            }
                            .padding(14)
                            .background(.quaternary.opacity(0.50), in: RoundedRectangle(cornerRadius: 17))
                            .contentShape(.rect(cornerRadius: 17))
                        }.buttonStyle(.plain).help("Continue \(item.title)")
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 24, for: .scrollContent)
            Divider().padding(.horizontal, 24)
            if model.matchingSeries.isEmpty {
                Text("All Manga").font(.title2.bold()).padding(.horizontal, 24)
            }
        }.padding(.top, 20)
    }
}

extension View {
    func bookCover(radius: CGFloat = 7) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
    }
}
