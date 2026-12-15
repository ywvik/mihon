import SwiftUI

struct MangaEntry<Controls: View>: View {
    let list: Bool
    let cover: MangaCover
    let title: String
    let subtitle: String
    let caption: String
    var progress: Double?
    let open: () -> Void
    @ViewBuilder let controls: () -> Controls
    @State private var hovered = false

    var body: some View {
        if list {
            HStack(spacing: 14) {
                Button(action: open) {
                    HStack(spacing: 14) {
                        artwork.frame(width: 58)
                        details
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                controls()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(hovered ? Color.primary.opacity(0.05) : .clear)
            )
            .onHover { hovered = $0 }
        } else {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .topTrailing) {
                    Button(action: open) {
                        artwork
                            .scaleEffect(hovered ? 1.015 : 1)
                            .animation(.snappy(duration: 0.18), value: hovered)
                    }.buttonStyle(.plain)
                    LiquidGlassGroup(spacing: 6) {
                        HStack(spacing: 6) { controls() }
                    }.padding(8)
                }
                Button(action: open) { details.contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            .onHover { hovered = $0 }
        }
    }

    private var artwork: some View {
        cover.overlay(alignment: .bottom) {
            if let progress {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 18)
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.5))
                        Rectangle()
                            .fill(Color.accentColor)
                            .scaleEffect(x: min(max(0, progress), 1), y: 1, anchor: .leading)
                    }
                    .frame(height: 4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .allowsHitTesting(false)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline).lineLimit(2)
            if !subtitle.isEmpty {
                Text(subtitle).font(.subheadline).lineLimit(1).foregroundStyle(.secondary)
            }
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
