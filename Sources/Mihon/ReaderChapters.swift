import SwiftUI

struct ReaderChapters: View {
    @Bindable var model: LibraryModel
    let item: Chapter
    @State private var search = ""

    var body: some View {
        let chapters = model.readerChapters(for: item)
        let matches = chapters.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
        let queued = Set((model.library.queue ?? []).map(\.id))
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find chapter", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 12)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 2, pinnedViews: [.sectionHeaders]) {
                        if !item.bookmarks.isEmpty && search.isEmpty {
                            Section {
                                ForEach(item.bookmarks.sorted(), id: \.self) { index in
                                    HStack {
                                        Button("Page \(index + 1)") { model.go(index) }
                                        Spacer()
                                        Button { model.bookmark(index) } label: { Image(systemName: "xmark") }
                                            .help("Remove page bookmark")
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                }
                            } header: { header("Page bookmarks") }
                        }
                        Section {
                            ForEach(matches) { chapter in
                                ReaderChapterRow(model: model, item: item, chapter: chapter,
                                                 queued: queued.contains(chapter.id))
                            }
                        } header: { header("Chapters · \(matches.count)") }
                    }.padding(.horizontal, 8).padding(.bottom, 12)
                }
                .disabled(model.loading)
                .onAppear { scroll.scrollTo(item.id, anchor: .center) }
                .onChange(of: item.id) { scroll.scrollTo(item.id, anchor: .center) }
                .overlay {
                    if matches.isEmpty && !search.isEmpty {
                        ContentUnavailableView {
                            Label("No matching chapters", systemImage: "magnifyingglass")
                        } actions: { Button("Clear Search") { search = "" } }
                    }
                }
            }
        }
        .padding(.top, 12)
        .background(.regularMaterial)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial)
    }
}

private struct ReaderChapterRow: View {
    let model: LibraryModel
    let item: Chapter
    let chapter: ChapterDestination
    let queued: Bool
    @State private var hovered = false

    var body: some View {
        let current = chapter.id == item.id
        HStack(spacing: 6) {
            Button {
                switch chapter {
                case .saved(let saved, _): model.open(saved.id)
                case .online:
                    model.autoplay = false
                    model.openChapter(chapter)
                }
            } label: {
                HStack(spacing: 8) {
                    if current {
                        Image(systemName: "book.fill").help("Reading now")
                    } else if case .online = chapter {
                        Image(systemName: queued ? "clock" : "icloud.and.arrow.down")
                            .help(queued ? "Queued" : "Download and read")
                    } else {
                        Image(systemName: "book.closed").help("Available offline")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chapter.title).font(.callout.weight(current ? .semibold : .regular)).lineLimit(2)
                        if case .online(let job, _) = chapter, let group = job.chapter.scanlator, !group.isEmpty {
                            Text(group).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if chapter.isRead(in: model.library) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Read")
                    }
                }
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(current ? Color.accentColor : .primary)
            if let origin = chapter.origin {
                let marked = model.library.starredChapters?.contains(origin) == true
                Button {
                    model.library.toggleChapterBookmark(origin)
                } label: {
                    Image(systemName: marked ? "bookmark.fill" : "bookmark")
                        .font(.caption)
                        .foregroundStyle(marked ? Color.accentColor : .secondary)
                        .frame(width: 22, height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).help(marked ? "Remove chapter bookmark" : "Bookmark chapter")
            }
        }
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(current ? Color.accentColor.opacity(0.14) : hovered ? Color.primary.opacity(0.06) : .clear)
        )
        .onHover { hovered = $0 }
    }
}
