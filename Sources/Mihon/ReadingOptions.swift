import SwiftUI

struct StatisticsView: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    private struct Summary {
        let libraryManga: Int
        let totalChapters: Int
        let readChapters: Int
        let downloadedChapters: Int
        let bookmarkedChapters: Int
        let bookmarkedPages: Int
        let inProgress: Int
        let readingSeconds: Double
        let topGenres: [(String, Int)]
        let topSources: [(String, Int)]
    }

    private func computeSummary() -> Summary {
        let follows = model.library.following
        let followedKeys = Set(follows.map(\.id))
        let localByOrigin = model.chaptersByOrigin
        let onDisk = model.existingChapterFiles
        let completedSet = model.library.onlineRead ?? []

        var totalChapters = 0
        var readChapters = 0
        var genreCounts = [String: Int]()
        var sourceCounts = [String: Int]()

        for entry in follows {
            totalChapters += entry.chapters.count
            for chapter in entry.chapters {
                let origin = entry.manga.origin(for: chapter)
                if localByOrigin[origin]?.completed ?? completedSet.contains(origin) {
                    readChapters += 1
                }
            }
            if !entry.source.isEmpty { sourceCounts[entry.source, default: 0] += 1 }
            for tag in entry.manga.genre ?? [] {
                let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { genreCounts[clean, default: 0] += 1 }
            }
        }

        let standalone = model.library.chapters.filter { item in
            guard let key = item.sourceSeriesKey else { return true }
            return !followedKeys.contains(key)
        }
        let localFolders = Set(standalone.map { $0.series.isEmpty ? $0.url : $0.url.deletingLastPathComponent() })
        totalChapters += standalone.count
        readChapters += standalone.filter(\.completed).count

        let downloaded = model.library.chapters.reduce(0) { acc, item in
            acc + ((item.origin == nil || onDisk.contains(item.id)) ? 1 : 0)
        }
        let seconds = model.library.chapters.reduce(0.0) { $0 + Double($1.readingSeconds ?? 0) }
        let topGenres = genreCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5)
        let topSources = sourceCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(5)

        return Summary(
            libraryManga: follows.count + localFolders.count,
            totalChapters: totalChapters,
            readChapters: readChapters,
            downloadedChapters: downloaded,
            bookmarkedChapters: model.library.starredChapters?.count ?? 0,
            bookmarkedPages: model.badge(for: .bookmarks),
            inProgress: model.library.chapters.filter(Shelf.current.contains).count,
            readingSeconds: seconds,
            topGenres: Array(topGenres),
            topSources: Array(topSources)
        )
    }

    var body: some View {
        let stats = computeSummary()
        let completion = stats.totalChapters > 0 ? Double(stats.readChapters) / Double(stats.totalChapters) : 0
        VStack(spacing: 0) {
            HStack {
                Text("Reading Statistics").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .horizontal, .bottom], 16)
            Form {
                Section("Library") {
                    LabeledContent("In library", value: stats.libraryManga.formatted())
                    LabeledContent("Total chapters", value: stats.totalChapters.formatted())
                    LabeledContent("Read chapters", value: stats.readChapters.formatted())
                    LabeledContent("Unread chapters", value: max(0, stats.totalChapters - stats.readChapters).formatted())
                    LabeledContent("Downloaded chapters", value: stats.downloadedChapters.formatted())
                    if stats.totalChapters > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Completion").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(completion.formatted(.percent.precision(.fractionLength(0))))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            AccentProgressBar(value: completion)
                        }
                    }
                }
                Section("Reading") {
                    LabeledContent("Time in the reader", value: Duration.seconds(stats.readingSeconds).formatted(.time(pattern: .hourMinuteSecond)))
                    LabeledContent("In progress", value: stats.inProgress.formatted())
                    LabeledContent("Bookmarked chapters", value: stats.bookmarkedChapters.formatted())
                    LabeledContent("Bookmarked pages", value: stats.bookmarkedPages.formatted())
                }
                if !stats.topSources.isEmpty {
                    Section("Top Sources") {
                        ForEach(stats.topSources, id: \.0) { name, count in
                            LabeledContent(name, value: "\(count)")
                        }
                    }
                }
                if !stats.topGenres.isEmpty {
                    Section("Top Genres") {
                        ForEach(stats.topGenres, id: \.0) { tag, count in
                            LabeledContent(tag, value: "\(count)")
                        }
                    }
                }
            }.formStyle(.grouped)
        }.frame(width: 460, height: 520)
    }
}
