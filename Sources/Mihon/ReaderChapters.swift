import SwiftUI

struct ReaderChapters: View {
    @Bindable var model: LibraryModel
    let item: Chapter
    @State private var search = ""

    var body: some View {
        let chapters = model.readerChapters(for: item)
        let matches = chapters.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }
        let queued = Set((model.library.queue ?? []).map(\.id))
        VStack(alignment: .leading) {
            TextField("Find chapter", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if !item.bookmarks.isEmpty && search.isEmpty {
                            Section {
                                ForEach(item.bookmarks.sorted(), id: \.self) { index in
                                    HStack {
                                        Button("Page \(index + 1)") { model.go(index) }
                                        Spacer()
                                        Button { model.bookmark(index) } label: { Image(systemName: "xmark") }
                                            .help("Remove page bookmark")
                                    }.buttonStyle(.plain).padding(.vertical, 7)
                                }
                            } header: { header("Page bookmarks") }
                        }
                        Section {
                            ForEach(matches) { chapter in
                                row(chapter, queued: queued)
                            }
                        } header: { header("Chapters · \(matches.count)") }
                    }.padding(.horizontal)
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
        }.padding(.top, 12)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { Divider() }
    }

    private func row(_ chapter: ChapterDestination, queued: Set<URL>) -> some View {
        let current = chapter.id == item.id
        return HStack(spacing: 8) {
            Button {
                switch chapter {
                case .saved(let saved, _): model.open(saved.id)
                case .online:
                    model.autoplay = false
                    model.openChapter(chapter)
                }
            } label: {
                HStack(spacing: 7) {
                    if current {
                        Image(systemName: "book.fill").help("Reading now")
                    } else if case .online = chapter {
                        let pending = queued.contains(chapter.id)
                        Image(systemName: pending ? "clock" : "icloud.and.arrow.down")
                            .help(pending ? "Queued" : "Download and read")
                    } else {
                        Image(systemName: "book.closed").help("Available offline")
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chapter.title).lineLimit(2)
                        if case .online(let job, _) = chapter, let group = job.chapter.scanlator, !group.isEmpty {
                            Text(group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if chapter.isRead(in: model.library) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.secondary).help("Read")
                    }
                }.padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(current ? Color.accentColor : .primary)
            if let origin = chapter.origin {
                let marked = model.library.starredChapters?.contains(origin) == true
                Button {
                    model.library.toggleChapterBookmark(origin)
                } label: {
                    Image(systemName: marked ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(marked ? Color.accentColor : .secondary)
                        .frame(width: 20, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).help(marked ? "Remove chapter bookmark" : "Bookmark chapter")
            }
        }.overlay(alignment: .bottom) { Divider() }
    }
}
