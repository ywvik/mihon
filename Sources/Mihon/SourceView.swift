import SwiftUI

struct SourceView: View {
    @Bindable var model: LibraryModel
    @Bindable var center: ExtensionCenter
    let source: MangaSource
    let api: ExtensionAPI
    @State private var showingWebsite = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button {
                    if center.title != nil { center.title = nil }
                    else { center.backToSources() }
                } label: {
                    Label(center.title == nil ? "Sources" : source.name, systemImage: "chevron.left")
                }.keyboardShortcut("[")
                if let title = center.title {
                    Text(title.title).font(.headline).lineLimit(1)
                    Spacer()
                    if let entry = model.library.subscriptions?[title.seriesKey] {
                        Button("Following") { model.seriesDetail = entry }
                    } else {
                        Button("Follow") {
                            model.library.follow(FollowedSeries(manga: title, source: source.name, chapters: center.chapters))
                        }.disabled(center.chapters.isEmpty)
                    }
                    Button { center.select(title, in: model) } label: { Image(systemName: "arrow.clockwise") }.help("Refresh chapters")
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
            if let title = center.title {
                ChapterList(model: model, manga: title, chapters: center.chapters).id(title.seriesKey)
            }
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
        let visible = model.library.browseResults(center.results)
        return VStack {
            HStack {
                TextField("Search \(source.name)", text: $center.search)
                    .textFieldStyle(.roundedBorder).onSubmit { center.fetch() }
                Button("Search") { center.fetch() }
                Toggle("Hide library entries", isOn: $model.library.hideFollowed)
                if !center.search.isEmpty {
                    Button("Clear") { center.search = ""; center.fetch() }
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 134, maximum: 210), spacing: 15, alignment: .top)], spacing: 16) {
                    ForEach(visible) { manga in
                        Button { center.select(manga, in: model) } label: {
                            VStack(alignment: .leading) {
                                OnlineCover(api: api, id: manga.id)
                                Text(manga.title).font(.headline).lineLimit(2)
                                if let author = manga.author { Text(author).foregroundStyle(.secondary).lineLimit(1) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.padding(.vertical, 10)
                if visible.isEmpty && !center.results.isEmpty {
                    ContentUnavailableView {
                        Label("Already in your library", systemImage: "books.vertical")
                    } actions: {
                        Button("Show All Titles") { model.library.hideFollowed = false }
                    }
                }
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

}

struct OnlineCover: View {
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
