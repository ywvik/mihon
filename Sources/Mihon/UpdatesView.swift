import SwiftUI

struct UpdatesView: View {
    @Bindable var model: LibraryModel

    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.year().month().day())
    }

    var body: some View {
        let updates = model.pendingUpdates
        let local = model.library.chaptersByOrigin
        let queued = Set((model.library.queue ?? []).map(\.id))
        let calendar = Calendar.current
        let days = Dictionary(grouping: updates) { calendar.startOfDay(for: $0.discovered) }

        Group {
            if updates.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let lastCheck = model.library.lastCheck {
                            Text("Last updated \(lastCheck.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .italic()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 18)
                                .padding(.top, 10)
                                .padding(.bottom, 6)
                        }
                        ForEach(days.keys.sorted(by: >), id: \.self) { day in
                            Text(dayTitle(day))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 18)
                                .padding(.top, 12)
                                .padding(.bottom, 6)
                            ForEach(days[day] ?? []) { item in
                                let saved = local[item.origin]
                                UpdateRowView(
                                    model: model,
                                    item: item,
                                    saved: saved,
                                    queued: queued.contains(item.origin),
                                    streaming: saved != nil && model.stream?.chapter.id == saved?.id
                                )
                                Divider().padding(.leading, 72)
                            }
                        }
                    }
                    .padding(.bottom, 18)
                }
            }
        }
        .searchable(text: $model.query, prompt: "Search updates")
        .toolbar {
            ToolbarItem {
                Button { model.checkUpdates() } label: {
                    Label("Check for Updates", systemImage: "arrow.clockwise")
                }
                .disabled(!model.canCheck)
                .help("Check library for new chapters (⌘R)")
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !model.query.isEmpty {
            ContentUnavailableView.search(text: model.query)
        } else if model.library.following.isEmpty {
            ContentUnavailableView {
                Label("No manga in your library", systemImage: "sparkles")
            } description: {
                Text("Add manga to your library from Browse or History to see newly released chapters here.")
            } actions: {
                Button("Browse Sources") { model.openExtensions() }
                    .buttonStyle(.borderedProminent)
                if model.library.chapters.contains(where: { $0.opened != nil }) {
                    Button("Open History") { model.shelf = .history }
                }
            }
        } else {
            ContentUnavailableView {
                Label("No recent updates", systemImage: "sparkles")
            } description: {
                if let lastCheck = model.library.lastCheck {
                    Text("Last checked \(lastCheck.formatted(.relative(presentation: .named))). New chapters released after your last check will appear here.")
                } else {
                    Text("New chapters for manga in your library will appear here when you check for updates.")
                }
            } actions: {
                Button("Check for Updates") { model.checkUpdates() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canCheck)
            }
        }
    }
}

private struct UpdateRowView: View {
    let model: LibraryModel
    let item: LibraryUpdateItem
    let saved: Chapter?
    let queued: Bool
    let streaming: Bool
    @State private var hovered = false

    private var savedOnDisk: Bool {
        saved.map { FileManager.default.fileExists(atPath: $0.url.path) } ?? false
    }

    private func openChapter() {
        if let saved, FileManager.default.fileExists(atPath: saved.url.path) {
            model.open(saved.id)
        } else if item.entry.manga.id >= 0 && !model.extensions.busy && !queued {
            model.extensions.read(item.chapter, manga: item.entry.manga, in: model)
        }
    }

    private func downloadChapter() {
        guard item.entry.manga.id >= 0 else { return }
        model.enqueue(item.entry.manga, chapters: [item.chapter])
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { model.seriesDetail = item.entry } label: {
                MangaCover(model: model, manga: item.entry.manga)
                    .frame(width: 42)
            }
            .buttonStyle(.plain)
            .help("Open \(item.entry.manga.title)")

            Button(action: openChapter) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.entry.manga.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                        Text(item.chapter.name)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if streaming {
                        Text(model.extensions.work ?? "Downloading…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let group = item.chapter.scanlator, !group.isEmpty {
                        Text(group)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            downloadButton
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .background(hovered ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovered = $0 }
        .contextMenu {
            Button(savedOnDisk ? "Read Offline" : "Read", action: openChapter)
            if !savedOnDisk && !queued && item.entry.manga.id >= 0 {
                Button("Download", action: downloadChapter)
            }
            Button("Open Manga") { model.seriesDetail = item.entry }
            Divider()
            Button("Mark as Read") { model.library.mark([item.origin], read: true) }
            Button("Dismiss Update") { model.dismissUpdate(item) }
        }
    }

    @ViewBuilder
    private var downloadButton: some View {
        if streaming {
            ProgressView()
                .controlSize(.small)
                .frame(width: 28, height: 28)
        } else if queued {
            Image(systemName: "clock")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .help("Queued for download")
        } else if savedOnDisk {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .help("Downloaded")
        } else if item.entry.manga.id >= 0 {
            Button(action: downloadChapter) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Download chapter")
        }
    }
}
