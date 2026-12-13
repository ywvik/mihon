import SwiftUI

struct SourceView: View {
    @Bindable var model: LibraryModel
    @Bindable var center: ExtensionCenter
    let source: MangaSource
    let api: ExtensionAPI
    @State private var chapterQuery = ""
    @State private var ascending = false
    @State private var showingWebsite = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button {
                    if center.title != nil { center.title = nil; chapterQuery = "" }
                    else { center.backToSources() }
                } label: {
                    Label(center.title == nil ? "Sources" : source.name, systemImage: "chevron.left")
                }.keyboardShortcut("[")
                if let title = center.title {
                    Text(title.title).font(.headline).lineLimit(1)
                    Spacer()
                    Button { center.select(title) } label: { Image(systemName: "arrow.clockwise") }.help("Refresh chapters")
                } else {
                    Text(source.name).font(.headline).lineLimit(1)
                    Spacer()
                    if source.supportsLatest {
                        Picker("Browse", selection: $center.latest) {
                            Text("Popular").tag(false)
                            Text("Latest").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().onChange(of: center.latest) {
                            center.search = ""
                            center.fetch()
                        }
                    }
                    if source.isConfigurable {
                        Button {
                            center.run("Loading settings…") { center.preferences = try await api.preferences(source) }
                        } label: { Label("Settings", systemImage: "gearshape") }
                    }
                }
                if source.website != nil && center.sourceFailure == nil {
                    Button { showingWebsite = true } label: { Image(systemName: "globe") }
                        .help("Open the source website")
                }
            }
            if let title = center.title { chapterList(title) }
            else { titles }
        }
        .padding(16)
        .sheet(isPresented: $showingWebsite) {
            if let url = source.website { SourceWebsite(url: url) }
        }
        .sheet(isPresented: Binding(get: { center.preferences != nil }, set: { if !$0 { center.preferences = nil } })) {
            SourcePreferencesView(center: center, source: source)
        }
    }

    private var titles: some View {
        VStack {
            HStack {
                TextField("Search \(source.name)", text: $center.search)
                    .textFieldStyle(.roundedBorder).onSubmit { center.fetch() }
                Button("Search") { center.fetch() }
                if !center.search.isEmpty {
                    Button("Clear") { center.search = ""; center.fetch() }
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 134, maximum: 210), spacing: 15, alignment: .top)], spacing: 16) {
                    ForEach(center.results) { manga in
                        Button { center.select(manga) } label: {
                            VStack(alignment: .leading) {
                                OnlineCover(api: api, id: manga.id)
                                Text(manga.title).font(.headline).lineLimit(2)
                                if let author = manga.author { Text(author).foregroundStyle(.secondary).lineLimit(1) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.vertical, 10)
                if center.nextPage != nil { Button("Load More") { center.fetch(more: true) } }
            }.overlay {
                if let failure = center.sourceFailure {
                    ContentUnavailableView {
                        Label("Can’t load \(source.name)", systemImage: "globe")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Retry") { center.fetch() }
                        if source.website != nil {
                            Button("Open Website") { showingWebsite = true }.buttonStyle(.borderedProminent)
                        }
                    }
                } else if center.results.isEmpty && !center.busy {
                    ContentUnavailableView.search(text: center.search)
                }
            }
        }
    }

    private func chapterList(_ title: OnlineManga) -> some View {
        let items = center.chapters.filter { chapterQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(chapterQuery) }
        var library = [URL: Chapter]()
        for chapter in model.library.chapters {
            if let origin = chapter.origin { library[origin] = chapter }
        }
        return VStack {
            if let description = title.description, !description.isEmpty {
                Text(description).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                TextField("Filter \(center.chapters.count) chapters", text: $chapterQuery).textFieldStyle(.roundedBorder)
                Toggle("Oldest first", isOn: $ascending).toggleStyle(.button)
            }
            if items.isEmpty {
                if center.busy {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !chapterQuery.isEmpty {
                    ContentUnavailableView {
                        Label("No matching chapters", systemImage: "magnifyingglass")
                    } actions: { Button("Clear Filter") { chapterQuery = "" } }
                } else {
                    ContentUnavailableView {
                        Label("No chapters available", systemImage: "book.closed")
                    } actions: { Button("Try Again") { center.select(title) } }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(ascending ? Array(items.reversed()) : items) { chapter in
                            chapterRow(chapter, saved: library[title.origin(for: chapter)])
                            Divider()
                        }
                    }.padding(.horizontal, 8)
                }
            }
        }
    }

    private func chapterRow(_ chapter: OnlineChapter, saved: Chapter?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(chapter.name).lineLimit(2).fontWeight(.medium)
                if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                    Text(scanlator).font(.caption).foregroundStyle(.secondary)
                }
                if let missing = saved?.missingPages {
                    Text("\(missing) unavailable").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if let saved, FileManager.default.fileExists(atPath: saved.url.path) {
                if saved.missingPages != nil {
                    Button("Retry") { center.download(chapter, in: model, open: false) }
                }
                Button(saved.opened == nil ? "Read Offline" : "Resume") { model.open(saved.id) }
            } else {
                Button { center.download(chapter, in: model, open: false) } label: {
                    Image(systemName: "arrow.down.circle")
                }.help("Save to library for offline reading")
                Button("Read") { center.download(chapter, in: model, open: true) }
            }
        }.padding(.vertical, 5)
    }
}

private struct OnlineCover: View {
    let api: ExtensionAPI
    let id: Int
    @State private var image: NSImage?

    var body: some View {
        Rectangle().fill(.quaternary).aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let image {
                    GeometryReader { geometry in
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                } else { Image(systemName: "book.closed").font(.title) }
            }.bookCover()
            .task(id: id) {
                if let bytes = try? await api.thumbnail(id), !Task.isCancelled { image = NSImage(data: bytes) }
            }
    }
}
