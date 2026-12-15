import SwiftUI

struct CoverBadge: Identifiable {
    let id: String
    let text: String
    let tint: Color

    init(_ text: String, tint: Color) {
        id = "\(text)-\(tint)"
        self.text = text
        self.tint = tint
    }
}

struct MangaEntry<Controls: View>: View {
    let list: Bool
    var displayMode: LibraryDisplayOptions.Mode = .comfortableGrid
    let cover: MangaCover
    let title: String
    let subtitle: String
    let caption: String
    var progress: Double?
    var badges: [CoverBadge] = []
    var selected = false
    let open: () -> Void
    @ViewBuilder let controls: () -> Controls
    @State private var hovered = false

    private var effectiveMode: LibraryDisplayOptions.Mode {
        list ? .list : displayMode
    }

    var body: some View {
        switch effectiveMode {
        case .list:
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        artwork.frame(width: 50)
                        details
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if !badges.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(badges) { badge in
                            badgePill(badge)
                        }
                    }
                }
                HStack(spacing: 4) { controls() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : hovered ? Color.primary.opacity(0.05) : .clear)
            )
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            .onHover { hovered = $0 }

        case .compactGrid:
            ZStack(alignment: .topTrailing) {
                Button(action: open) {
                    artwork
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 8)
                            .padding(.top, 26)
                            .background(
                                LinearGradient(colors: [.clear, .black.opacity(0.78)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .allowsHitTesting(false)
                        }
                        .scaleEffect(hovered ? 1.015 : 1)
                        .animation(.snappy(duration: 0.18), value: hovered)
                }.buttonStyle(.plain)
                badgeOverlay
                gridControlsOverlay
            }
            .overlay(selectionRing)
            .onHover { hovered = $0 }

        case .coverOnlyGrid:
            ZStack(alignment: .topTrailing) {
                Button(action: open) {
                    artwork
                        .scaleEffect(hovered ? 1.015 : 1)
                        .animation(.snappy(duration: 0.18), value: hovered)
                }.buttonStyle(.plain).help(title)
                badgeOverlay
                gridControlsOverlay
            }
            .overlay(selectionRing)
            .onHover { hovered = $0 }

        case .comfortableGrid:
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Button(action: open) {
                        artwork
                            .scaleEffect(hovered ? 1.015 : 1)
                            .animation(.snappy(duration: 0.18), value: hovered)
                    }.buttonStyle(.plain)
                    badgeOverlay
                    gridControlsOverlay
                }
                .overlay(selectionRing)
                Button(action: open) { details.contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            .onHover { hovered = $0 }
        }
    }

    @ViewBuilder
    private var badgeOverlay: some View {
        if !badges.isEmpty {
            HStack(spacing: 3) {
                ForEach(badges) { badge in
                    badgePill(badge)
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }

    private var gridControlsOverlay: some View {
        LiquidGlassGroup(spacing: 6) {
            HStack(spacing: 6) { controls() }
        }.padding(7)
    }

    @ViewBuilder
    private var selectionRing: some View {
        if selected {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2.5)
                .allowsHitTesting(false)
        }
    }

    private func badgePill(_ badge: CoverBadge) -> some View {
        Text(badge.text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(badge.tint, in: Capsule())
    }

    private var artwork: some View {
        cover.overlay(alignment: .bottom) {
            if let progress, progress > 0, progress < 1 {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 16)
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.5))
                        Rectangle()
                            .fill(Color.accentColor)
                            .scaleEffect(x: min(max(0, progress), 1), y: 1, anchor: .leading)
                    }
                    .frame(height: 3.5)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .allowsHitTesting(false)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(effectiveMode.isList ? 1 : 2)
            if !subtitle.isEmpty {
                Text(subtitle).font(.callout).lineLimit(1).foregroundStyle(.secondary)
            }
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
