import SwiftUI

struct SourceView: View {
    @Bindable var model: LibraryModel
    @Bindable var center: ExtensionCenter
    let source: MangaSource
    let api: ExtensionAPI
    @State private var showingWebsite = false
    @State private var tracking = false

    var body: some View {
        Group {
            if let title = center.title {
                let webTarget = title.webURL ?? (center.sourceFailure == nil ? source.website : nil)
                ChapterList(
                    model: model,
                    manga: title,
                    chapters: center.chapters,
                    sourceName: source.name,
                    backLabel: title.title == source.name ? "Back" : source.name,
                    onBack: { center.title = nil },
                    onRefresh: { center.select(title, in: model) },
                    onOpenWeb: webTarget != nil ? { showingWebsite = true } : nil,
                    onFollow: {
                        if let entry = model.library.subscriptions?[title.seriesKey] {
                            model.seriesDetail = entry
                        } else {
                            model.followSeries(title, source: source.name, chapters: center.chapters)
                        }
                    },
                    onTracking: { tracking = true },
                    onTagSearch: { tag in
                        center.title = nil
                        center.search = tag
                        center.fetch()
                    }
                )
                .id(title.seriesKey)
            } else {
                VStack(spacing: 0) {
                    sourceHeader
                    Divider()
                    titles
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
        }
        .sheet(isPresented: $showingWebsite) {
            if let url = center.title?.webURL ?? source.website { SourceWebsite(url: url) }
        }
        .sheet(isPresented: $tracking) {
            if let title = center.title { TrackingView(api: api, manga: title) }
        }
        .sheet(isPresented: Binding(get: { center.preferences != nil }, set: { if !$0 { center.preferences = nil } })) {
            SourcePreferencesView(center: center, source: source)
        }
    }

    private var sourceHeader: some View {
        HStack(spacing: 10) {
            Button { center.backToSources() } label: {
                Label("Sources", systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("[")
            Text(source.name).font(.headline).lineLimit(1)
            Spacer()
            if source.supportsLatest {
                Picker("Browse", selection: $center.latest) {
                    Text("Popular").tag(false)
                    Text("Latest").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: center.latest) {
                    center.search = ""
                    center.fetch()
                }
            }
            if source.isConfigurable {
                Button {
                    center.run("Loading settings…") { center.preferences = try await api.preferences(source) }
                } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help("Source settings")
            }
            if source.website != nil && center.sourceFailure == nil {
                Button { showingWebsite = true } label: { Image(systemName: "globe") }
                    .buttonStyle(.borderless)
                    .help("Open the source website")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    private var titles: some View {
        let visible = model.library.browseResults(center.results)
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search \(source.name)", text: $center.search)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { center.fetch() }
                Button("Search") { center.fetch() }
                Toggle("Hide library entries", isOn: $model.library.hideFollowed)
                if !center.search.isEmpty {
                    Button("Clear") { center.search = ""; center.fetch() }
                }
            }
            ScrollView {
                MangaGrid {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, manga in
                        let inLibrary = model.library.subscriptions?[manga.seriesKey] != nil
                        let badges = inLibrary ? [CoverBadge("In library", tint: .accentColor)] : []
                        MangaEntry(list: false, cover: MangaCover(model: model, manga: manga),
                                   title: manga.title, subtitle: manga.author ?? "", caption: "",
                                   badges: badges,
                                   open: { center.select(manga, in: model) }) {}
                            .opacity(inLibrary ? 0.72 : 1)
                            .onAppear {
                                if index >= max(0, visible.count - 4), center.nextPage != nil, !center.busy {
                                    center.fetch(more: true)
                                }
                            }
                    }
                }.padding(.vertical, 8)
                if visible.isEmpty && !center.results.isEmpty {
                    ContentUnavailableView {
                        Label("Already in your library", systemImage: "books.vertical")
                    } actions: {
                        Button("Show All Titles") { model.library.hideFollowed = false }
                    }
                }
                if center.nextPage != nil {
                    if center.busy {
                        ProgressView().controlSize(.small).padding(.vertical, 12)
                    } else {
                        Button("Load More") { center.fetch(more: true) }.padding(.vertical, 8)
                    }
                }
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
