import SwiftUI

struct LocalSeriesView<RowMenu: View>: View {
    @Bindable var model: LibraryModel
    let folder: URL
    let chapters: [Chapter]
    @ViewBuilder let rowMenu: (Chapter) -> RowMenu

    @State private var descending = true
    @State private var query = ""
    @State private var searching = false

    private var orderedAscending: [Chapter] { chapters.sorted(by: LibraryModel.compare) }
    private var lead: Chapter? { orderedAscending.first }
    private var title: String { lead.flatMap { $0.series.isEmpty ? nil : $0.series } ?? folder.lastPathComponent }
    private var author: String { chapters.first(where: { !$0.author.isEmpty })?.author ?? "" }
    private var isFavorite: Bool { chapters.contains(where: \.favorite) }
    private var remaining: [Chapter] { orderedAscending.filter { !$0.completed } }
    private var resumeChapter: Chapter? {
        remaining.filter { $0.opened != nil }.max { ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast) } ?? remaining.first
    }
    private var displayed: [Chapter] {
        let base = descending ? Array(orderedAscending.reversed()) : orderedAscending
        return query.isEmpty ? base : base.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let splitLayout = model.library.displayOptions.interfaceStyle == .floatingDock
        Group {
            if splitLayout {
                HStack(spacing: 0) {
                    ScrollView { seriesHeader(compact: true) }
                        .frame(width: 248)
                        .background(.quaternary.opacity(0.14))
                    Divider()
                    VStack(spacing: 0) {
                        sectionHeader
                        Divider()
                        ScrollView { rowsList }
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        seriesHeader(compact: false)
                        sectionHeader
                        Divider()
                        rowsList
                    }
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let next = resumeChapter ?? orderedAscending.first {
                let hasProgress = chapters.contains { $0.opened != nil }
                let restarting = resumeChapter == nil
                FloatingResumeButton(
                    label: restarting ? "Read Again" : (hasProgress ? "Resume" : "Start"),
                    help: "Open \(next.title)"
                ) { model.open(next.id, at: restarting ? 0 : nil) }
                .padding(18)
            }
        }
    }

    private func seriesHeader(compact: Bool) -> some View {
        let unreadCount = remaining.count
        let allRead = unreadCount == 0
        return ZStack(alignment: .top) {
            CoverBackdrop(image: lead?.sourceSeriesKey.flatMap { model.seriesCovers.cached($0) }, height: 165)
            VStack(alignment: compact ? .center : .leading, spacing: 10) {
                if compact {
                    if let lead { MangaCover(model: model, item: lead).frame(width: 108) }
                    titleSummary(unreadCount: unreadCount, allRead: allRead, centered: true)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) { actions(allRead: allRead) }
                } else {
                    HStack(alignment: .center, spacing: 14) {
                        if let lead { MangaCover(model: model, item: lead).frame(width: 84) }
                        titleSummary(unreadCount: unreadCount, allRead: allRead, centered: false)
                    }
                    HStack(spacing: 4) { actions(allRead: allRead) }
                }
            }
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 10)
        }
    }

    private func titleSummary(unreadCount: Int, allRead: Bool, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            Text(title).font(.title3.bold()).lineLimit(2)
                .multilineTextAlignment(centered ? .center : .leading).textSelection(.enabled)
            if !author.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "person").font(.caption)
                    Text(author).font(.callout).lineLimit(1)
                }.foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                Image(systemName: allRead ? "checkmark.circle" : "books.vertical").font(.caption)
                Text(allRead ? "Completed" : "\(unreadCount) unread")
                Text("·")
                Text(chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters")
            }.font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    @ViewBuilder
    private func actions(allRead: Bool) -> some View {
        HeaderActionTile(title: isFavorite ? "Favorited" : "Favorite",
                         symbol: isFavorite ? "heart.fill" : "heart", active: isFavorite) {
            let target = !isFavorite
            for item in chapters { model.edit(item.id) { $0.favorite = target } }
        }
        HeaderActionTile(title: allRead ? "Mark unread" : "Mark all read",
                         symbol: allRead ? "eye.slash" : "checkmark.circle") {
            let markRead = !allRead
            for item in chapters {
                model.edit(item.id) { $0.completed = markRead; if !markRead { $0.page = 0; $0.opened = nil } }
            }
        }
        HeaderActionTile(title: "Show in Finder", symbol: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private var sectionHeader: some View {
        let readCount = chapters.count - remaining.count
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(query.isEmpty ? (chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters")
                     : "\(displayed.count) of \(chapters.count) chapters")
                    .font(.subheadline.weight(.semibold))
                if readCount > 0 && !chapters.isEmpty {
                    Text("· \(readCount) read").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                CompactSearchField(placeholder: "Search chapters", text: $query, active: $searching)
                Button { descending.toggle() } label: {
                    Image(systemName: descending ? "arrow.down" : "arrow.up").frame(width: 24, height: 24).contentShape(Circle())
                }.buttonStyle(.plain).foregroundStyle(.secondary).help(descending ? "Newest chapter first" : "First chapter first")
            }
            if readCount > 0 && !chapters.isEmpty {
                ProgressView(value: Double(readCount), total: Double(chapters.count))
                    .progressViewStyle(.linear)
                    .controlSize(.mini)
                    .tint(.accentColor)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 7)
    }

    private var rowsList: some View {
        LazyVStack(spacing: 0) {
            ForEach(displayed) { item in
                LocalChapterRow(item: item) { model.open(item.id) }.contextMenu { rowMenu(item) }
                Divider().padding(.leading, 18)
            }
        }.padding(.bottom, 72)
    }
}

private struct LocalChapterRow: View {
    let item: Chapter
    let open: () -> Void
    @State private var hovered = false

    private var subtitle: String {
        if let missing = item.missingPages { return "\(missing) unavailable · Retry in Extensions" }
        if item.completed { return "Completed" }
        if item.opened != nil { return "Page \(item.page + 1) of \(item.count)" }
        return "Unread"
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if !item.bookmarks.isEmpty { Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(.tint) }
                        Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                            .foregroundStyle(item.completed ? .secondary : .primary)
                    }
                    Text(subtitle).font(.caption)
                        .foregroundStyle(item.missingPages != nil ? AnyShapeStyle(.orange) : AnyShapeStyle(item.completed ? .tertiary : .secondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.completed {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary)
                } else if item.opened != nil && item.count > 0 {
                    Text("\(Int((item.progress * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(hovered ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovered = $0 }
    }
}
