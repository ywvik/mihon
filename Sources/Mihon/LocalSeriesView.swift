import SwiftUI

struct LocalSeriesView<RowMenu: View>: View {
    @Bindable var model: LibraryModel
    let folder: URL
    let chapters: [Chapter]
    @ViewBuilder let rowMenu: (Chapter) -> RowMenu

    @State private var descending = true
    @State private var query = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool

    private var orderedAscending: [Chapter] {
        chapters.sorted(by: LibraryModel.compare)
    }

    private var lead: Chapter? { orderedAscending.first }

    private var title: String {
        if let series = lead?.series, !series.isEmpty { return series }
        return folder.lastPathComponent
    }

    private var author: String {
        chapters.first(where: { !$0.author.isEmpty })?.author ?? ""
    }

    private var isFavorite: Bool {
        chapters.contains(where: \.favorite)
    }

    private var remaining: [Chapter] {
        orderedAscending.filter { !$0.completed }
    }

    private var resumeChapter: Chapter? {
        let inProgress = remaining.filter { $0.opened != nil }.max {
            ($0.opened ?? .distantPast) < ($1.opened ?? .distantPast)
        }
        return inProgress ?? remaining.first
    }

    private var displayed: [Chapter] {
        let base = descending ? Array(orderedAscending.reversed()) : orderedAscending
        guard !query.isEmpty else { return base }
        return base.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        let leadItem = lead
        let backdrop = leadItem?.sourceSeriesKey.flatMap { model.seriesCovers.cached($0) }
        let unreadCount = remaining.count
        let allRead = unreadCount == 0

        ScrollView {
            VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    if let backdrop {
                        Image(decorative: backdrop, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 170)
                            .blur(radius: 22)
                            .opacity(0.22)
                            .clipped()
                            .mask(LinearGradient(colors: [.black, .black.opacity(0.5), .clear],
                                                 startPoint: .top, endPoint: .bottom))
                            .allowsHitTesting(false)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 14) {
                            if let leadItem {
                                MangaCover(model: model, item: leadItem)
                                    .frame(width: 84)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title)
                                    .font(.title3.bold())
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                                if !author.isEmpty {
                                    HStack(spacing: 4) {
                                        Image(systemName: "person").font(.caption)
                                        Text(author).font(.callout).lineLimit(1)
                                    }
                                    .foregroundStyle(.secondary)
                                }
                                HStack(spacing: 5) {
                                    Image(systemName: allRead ? "checkmark.circle" : "books.vertical")
                                        .font(.caption)
                                    Text(allRead ? "Completed" : "\(unreadCount) unread")
                                    Text("·")
                                    Text(chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters")
                                }
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        HStack(spacing: 4) {
                            LocalSeriesAction(
                                title: isFavorite ? "Favorited" : "Favorite",
                                symbol: isFavorite ? "heart.fill" : "heart",
                                active: isFavorite
                            ) {
                                let target = !isFavorite
                                for item in chapters { model.edit(item.id) { $0.favorite = target } }
                            }
                            LocalSeriesAction(
                                title: allRead ? "Mark unread" : "Mark all read",
                                symbol: allRead ? "eye.slash" : "checkmark.circle",
                                active: false
                            ) {
                                let markRead = !allRead
                                for item in chapters {
                                    model.edit(item.id) {
                                        $0.completed = markRead
                                        if !markRead { $0.page = 0; $0.opened = nil }
                                    }
                                }
                            }
                            LocalSeriesAction(
                                title: "Show in Finder",
                                symbol: "folder",
                                active: false
                            ) {
                                NSWorkspace.shared.activateFileViewerSelecting([folder])
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }

                HStack(spacing: 8) {
                    Text(query.isEmpty
                         ? (chapters.count == 1 ? "1 chapter" : "\(chapters.count) chapters")
                         : "\(displayed.count) of \(chapters.count) chapters")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if searching || !query.isEmpty {
                        HStack(spacing: 4) {
                            TextField("Search chapters", text: $query)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .frame(width: 180)
                                .focused($searchFocused)
                            Button {
                                query = ""
                                searching = false
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Close search")
                        }
                    } else {
                        Button {
                            searching = true
                            searchFocused = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Search chapters")
                    }
                    Button { descending.toggle() } label: {
                        Image(systemName: descending ? "arrow.down" : "arrow.up")
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(descending ? "Newest chapter first" : "First chapter first")
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 7)

                Divider()

                LazyVStack(spacing: 0) {
                    ForEach(displayed) { item in
                        LocalChapterRow(item: item, open: { model.open(item.id) })
                            .contextMenu { rowMenu(item) }
                        Divider().padding(.leading, 18)
                    }
                }
                .padding(.bottom, 72)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let next = resumeChapter ?? orderedAscending.first {
                let hasProgress = chapters.contains { $0.opened != nil }
                let restarting = resumeChapter == nil
                Button {
                    model.open(next.id, at: restarting ? 0 : nil)
                } label: {
                    Label(restarting ? "Read Again" : (hasProgress ? "Resume" : "Start"), systemImage: "play.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .liquidGlass(in: Capsule(), interactive: true, tint: .accentColor)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Open \(next.title)")
                .padding(18)
            }
        }
    }
}

private struct LocalSeriesAction: View {
    let title: String
    let symbol: String
    let active: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.06) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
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
                        if !item.bookmarks.isEmpty {
                            Image(systemName: "bookmark.fill")
                                .font(.caption2)
                                .foregroundStyle(.tint)
                        }
                        Text(item.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .foregroundStyle(item.completed ? .secondary : .primary)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(item.missingPages != nil ? AnyShapeStyle(.orange) : AnyShapeStyle(item.completed ? .tertiary : .secondary))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.completed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                } else if item.opened != nil && item.count > 0 {
                    Text("\(Int((item.progress * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(hovered ? Color.primary.opacity(0.045) : .clear)
        .onHover { hovered = $0 }
    }
}
