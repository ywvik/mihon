import SwiftUI

struct SourceMatches: Identifiable {
    let source: MangaSource
    let titles: [OnlineManga]
    let failure: String?
    var id: String { source.id }
}

extension ExtensionAPI {
    func search(_ query: String, sources: [MangaSource],
                receive: @MainActor (SourceMatches) -> Void) async {
        await withTaskGroup(of: SourceMatches.self) { group in
            for (index, source) in sources.enumerated() {
                if index >= 4, let result = await group.next(), !Task.isCancelled { await receive(result) }
                guard !Task.isCancelled else { return }
                group.addTask {
                    do {
                        let page = try await manga(source: source, query: query, latest: false, page: 1)
                        return SourceMatches(source: source, titles: page.mangaList, failure: nil)
                    } catch {
                        return SourceMatches(source: source, titles: [], failure: source.browseFailure(error))
                    }
                }
            }
            for await result in group where !Task.isCancelled { await receive(result) }
        }
    }
}

extension Library {
    var hideFollowed: Bool {
        get { preferences.hideLibraryEntries == true }
        set { preferences.hideLibraryEntries = newValue }
    }

    func browseResults(_ titles: [OnlineManga]) -> [OnlineManga] {
        guard hideFollowed, let subscriptions else { return titles }
        return titles.filter { subscriptions[$0.seriesKey] == nil }
    }

    mutating func migrate(_ entry: FollowedSeries, to manga: OnlineManga, source: String,
                          chapters: [OnlineChapter]) throws {
        guard subscriptions?[entry.id] != nil, !chapters.isEmpty,
              subscriptions?[manga.seriesKey] == nil || (entry.manga.id < 0 && manga.seriesKey == entry.id) else {
            throw ReadingError("Choose a different series with available chapters that you aren’t already following.")
        }
        let previous = Dictionary(grouping: entry.chapters, by: \.name)
        let replacements = Dictionary(grouping: chapters, by: \.name)
        let read = Set(self.chapters.filter(\.completed).compactMap(\.origin)).union(onlineRead ?? [])
        var completed = Set<URL>()
        var stars = starredChapters ?? []
        for item in chapters {
            guard replacements[item.name]?.count == 1, let candidates = previous[item.name],
                  candidates.count == 1, let old = candidates.first else { continue }
            let origin = entry.manga.origin(for: old)
            if read.contains(origin) { completed.insert(manga.origin(for: item)) }
            if stars.contains(origin) { stars.insert(manga.origin(for: item)) }
        }
        mark(completed, read: true)
        starredChapters = stars
        if entry.id != manga.seriesKey, let options = chapterOptions?[entry.id],
           chapterOptions?[manga.seriesKey] == nil {
            setOptions(options.shared, for: manga.seriesKey)
        }
        subscriptions?.removeValue(forKey: entry.id)
        follow(FollowedSeries(manga: manga, source: source, chapters: chapters, notes: entry.notes,
                              categories: entry.categories, autoDownload: entry.autoDownload))
    }
}

struct SourceSearch: View {
    @Bindable var model: LibraryModel
    let api: ExtensionAPI
    let sources: [MangaSource]
    var replacing: FollowedSeries?
    var initialQuery = ""
    @State private var query = ""
    @State private var submitted = ""
    @State private var matches = [SourceMatches]()
    @State private var pinnedOnly = false
    @State private var candidate: OnlineManga?
    @State private var migrating = false
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pins = model.library.pinnedSources ?? []
        let targets = sources.filter { !pinnedOnly || pins.contains($0.id) }
        let visible = matches.map { result in
            replacing == nil ? model.library.browseResults(result.titles) : result.titles
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(replacing == nil ? "Search Sources" : "Change Source").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField("Search manga", text: $query).textFieldStyle(.roundedBorder).onSubmit { submit() }
                if !pins.isEmpty { Toggle("Pinned only", isOn: $pinnedOnly) }
                Button("Search \(targets.count) sources") { submit() }.disabled(targets.isEmpty)
            }
            if replacing == nil {
                Toggle("Hide entries already in library", isOn: $model.library.hideFollowed)
            }
            if let failure { Text(failure).foregroundStyle(.orange) }
            if submitted.isEmpty {
                Text("Search the first page of results from each visible source.").foregroundStyle(.secondary)
                Spacer()
            } else {
                HStack {
                    if matches.count < targets.count { ProgressView().controlSize(.small) }
                    Text("\(matches.count) of \(targets.count) sources · \(visible.reduce(0) { $0 + $1.count }) results")
                }.foregroundStyle(.secondary)
                List(Array(zip(matches, visible)), id: \.0.id) { result, titles in
                    Section("\(result.source.name) · \(result.source.lang.uppercased())") {
                        if titles.isEmpty {
                            let message = result.titles.isEmpty ? "No matches" : "All matches are already in your library"
                            Text(result.failure ?? message).foregroundStyle(.secondary)
                        }
                        ForEach(titles) { manga in
                            Button {
                                if replacing != nil { candidate = manga }
                                else { open(manga, in: result) }
                            } label: {
                                HStack {
                                    MangaCover(model: model, manga: manga).frame(width: 36, height: 50)
                                    Text(manga.title).lineLimit(2)
                                    Spacer()
                                    if replacing == nil && model.library.subscriptions?[manga.seriesKey] != nil {
                                        Text("In library")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.tint)
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .disabled(migrating).overlay { if migrating { ProgressView() } }
        .frame(width: 560, height: 430).padding(20)
        .onAppear {
            if let replacing {
                query = replacing.manga.title
            } else if !initialQuery.isEmpty {
                query = initialQuery
                submit()
            }
        }
        .onChange(of: pinnedOnly) { submitted = "" }
        .task(id: submitted) {
            matches = []
            guard !submitted.isEmpty else { return }
            await api.search(submitted, sources: targets) { matches.append($0) }
        }
        .confirmationDialog("Change source?", isPresented: Binding(get: { candidate != nil },
            set: { if !$0 { candidate = nil } }), presenting: candidate) { manga in
            Button("Use \(manga.title)") { migrate(to: manga) }
        } message: { _ in
            Text("Notes and categories move with the series. Read status and bookmarks transfer for unique matching chapter names. Existing downloads stay in the library.")
        }
    }

    private func submit() {
        submitted = query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func open(_ manga: OnlineManga, in result: SourceMatches) {
        let center = model.extensions
        center.backToSources()
        center.source = result.source
        center.search = submitted
        center.results = result.titles
        center.select(manga, in: model)
        dismiss()
    }

    private func migrate(to manga: OnlineManga) {
        guard let replacing, let source = sources.first(where: { $0.id == manga.sourceId }) else { return }
        migrating = true
        Task {
            defer { migrating = false }
            do {
                let chapters = try await api.chapters(manga.id)
                try model.library.migrate(replacing, to: manga, source: source.name, chapters: chapters)
                dismiss()
                model.seriesDetail = nil
            } catch { failure = error.localizedDescription }
        }
    }
}
