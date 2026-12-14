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

    var body: some View {
        if list {
            HStack(spacing: 14) {
                Button(action: open) {
                    HStack(spacing: 14) {
                        artwork.frame(width: 64)
                        details
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                controls()
            }
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Divider() }
        } else {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .topTrailing) {
                    Button(action: open) { artwork }.buttonStyle(.plain)
                    HStack(spacing: 5) { controls() }.padding(7)
                }
                Button(action: open) { details.contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }
    }

    private var artwork: some View {
        cover.overlay(alignment: .bottom) {
            if let progress {
                GeometryReader { proxy in
                    Rectangle().fill(Color.accentColor).frame(width: proxy.size.width * progress)
                }.frame(height: 4).background(.black.opacity(0.5)).padding(.horizontal, 3)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline).lineLimit(2)
            if !subtitle.isEmpty {
                Text(subtitle).lineLimit(1).foregroundStyle(.secondary)
            }
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
