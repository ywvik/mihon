import SwiftUI

struct MangaEntry<Controls: View>: View {
    let list: Bool
    let cover: MangaCover
    let title: String
    let subtitle: String
    let caption: String
    var progress: Double?
    var badge: String? = nil
    let open: () -> Void
    @ViewBuilder let controls: () -> Controls
    @State private var hovered = false

    var body: some View {
        if list {
            HStack(spacing: 12) {
                Button(action: open) {
                    HStack(spacing: 12) {
                        artwork.frame(width: 50)
                        details
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                HStack(spacing: 4) { controls() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.05) : .clear)
            )
            .onHover { hovered = $0 }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Button(action: open) {
                        artwork
                            .scaleEffect(hovered ? 1.015 : 1)
                            .animation(.snappy(duration: 0.18), value: hovered)
                    }.buttonStyle(.plain)
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.accentColor, in: Capsule())
                            .padding(7)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }
                    LiquidGlassGroup(spacing: 6) {
                        HStack(spacing: 6) { controls() }
                    }.padding(7)
                }
                Button(action: open) { details.contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            .onHover { hovered = $0 }
        }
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
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(list ? 1 : 2)
            if !subtitle.isEmpty {
                Text(subtitle).font(.callout).lineLimit(1).foregroundStyle(.secondary)
            }
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
