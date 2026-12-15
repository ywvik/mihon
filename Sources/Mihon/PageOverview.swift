import SwiftUI

struct PageOverview: View {
    @Bindable var model: LibraryModel
    let document: Document
    let item: Chapter
    @State private var bookmarkedOnly = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pages").font(.title2.bold())
                Spacer()
                Picker("Show", selection: $bookmarkedOnly) {
                    Text("All \(document.pages.count)").tag(false)
                    Text("Bookmarks").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("Done") { model.showPages = false }.keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider()
            if bookmarkedOnly && item.bookmarks.isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "bookmark",
                                       description: Text("Click a page’s bookmark to save your place."))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 113), spacing: 16)], spacing: 20) {
                            ForEach(bookmarkedOnly ? item.bookmarks.sorted() : Array(document.pages.indices), id: \.self) { index in
                                thumbnail(index).id(index)
                            }
                        }.padding(20)
                    }.onAppear { proxy.scrollTo(item.page, anchor: .center) }
                }
            }
        }.frame(width: 665, height: 435)
    }

    private func thumbnail(_ index: Int) -> some View {
        let selected = model.visible.contains(index)
        let bookmarked = item.bookmarks.contains(index)
        return VStack(spacing: 8) {
            Button {
                model.go(index)
                model.showPages = false
            } label: {
                Miniature(page: document.pages[index])
                    .bookCover(radius: 4)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 6).stroke(.tint, lineWidth: 3).padding(-3)
                        }
                    }
            }.buttonStyle(.plain).accessibilityLabel("Go to page \(index + 1)")
            HStack {
                Text("Page \(index + 1)").font(.callout.weight(selected ? .semibold : .regular))
                Spacer()
                Button { model.bookmark(index) } label: {
                    Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(bookmarked ? Color.accentColor : .secondary)
                }.buttonStyle(.plain).help(bookmarked ? "Remove bookmark" : "Bookmark page")
            }
        }
    }
}

private struct Miniature: View {
    let page: Page
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        let preview = image ?? PageCache.shared.cached(for: page, limit: 384, part: .whole, crop: false)
        Rectangle().fill(.quaternary).aspectRatio(0.72, contentMode: .fit)
            .overlay {
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                } else if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                } else { ProgressView().controlSize(.small) }
            }
            .task(id: page) {
                guard !page.pending else { return }
                let bitmap = await PageCache.shared.image(for: page, limit: 384)
                if !Task.isCancelled { image = bitmap; failed = bitmap == nil }
            }
    }
}
