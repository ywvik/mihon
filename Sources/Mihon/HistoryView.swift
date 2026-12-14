import SwiftUI

extension Chapter {
    var seriesIdentifier: String {
        if let onlineSeries { return onlineSeries }
        return (series.isEmpty ? url : url.deletingLastPathComponent()).absoluteString
    }
}

extension Library {
    mutating func clearHistory(for chapter: Chapter? = nil, entireSeries: Bool = false) {
        for index in chapters.indices {
            if let chapter {
                let item = chapters[index]
                let matches = entireSeries ? item.seriesIdentifier == chapter.seriesIdentifier : item.id == chapter.id
                if !matches { continue }
            }
            chapters[index].opened = nil
        }
    }
}

extension LibraryModel {
    var history: [Chapter] {
        var seen = Set<String>()
        return filtered.filter { seen.insert($0.seriesIdentifier).inserted }
    }
}

struct HistoryView<Actions: View>: View {
    @Bindable var model: LibraryModel
    let actions: (Chapter) -> Actions
    @State private var removing: Chapter?
    @State private var clearing = false

    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.year().month().day())
    }

    var body: some View {
        let calendar = Calendar.current
        let days = Dictionary(grouping: model.history) { calendar.startOfDay(for: $0.opened ?? .distantPast) }
        List {
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section(dayTitle(day)) {
                    ForEach(days[day] ?? []) { item in
                        HStack(spacing: 14) {
                            Button { model.open(item.id) } label: {
                                HStack(spacing: 14) {
                                    Cover(item: item).frame(width: 52).clipShape(RoundedRectangle(cornerRadius: 5))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.series.isEmpty ? item.title : item.series).font(.headline)
                                        let time = item.opened?.formatted(date: .omitted, time: .shortened) ?? ""
                                        Text([item.series.isEmpty ? "" : item.title, time, "Page \(item.page + 1)"]
                                            .filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.contentShape(Rectangle())
                            }
                            Button { model.edit(item.id) { $0.favorite.toggle() } } label: {
                                Image(systemName: item.favorite ? "heart.fill" : "heart")
                            }.help(item.favorite ? "Remove from favorites" : "Add to favorites")
                            Button { removing = item } label: { Image(systemName: "trash") }
                                .help("Remove from History")
                        }.padding(.vertical, 6).buttonStyle(.plain).contextMenu { actions(item) }
                    }
                }
            }
        }
        .listStyle(.inset)
        .overlay { if days.isEmpty { ContentUnavailableView.search(text: model.query) } }
        .searchable(text: $model.query, prompt: "Search history")
        .toolbar {
            Button { clearing = true } label: { Label("Clear History", systemImage: "trash") }
                .help("Clear all reading history")
        }
        .confirmationDialog("Remove from history?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { item in
            Button("Remove This Chapter", role: .destructive) { model.library.clearHistory(for: item) }
            Button("Remove Entire Series", role: .destructive) { model.library.clearHistory(for: item, entireSeries: true) }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text("Remove the reading date for “\(item.title)” or its series. Progress and bookmarks stay saved.") }
        .confirmationDialog("Clear all reading history?", isPresented: $clearing) {
            Button("Clear History", role: .destructive) { model.library.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This clears History and Continue Reading, including entries outside the search results. Progress and bookmarks stay saved.") }
    }
}
