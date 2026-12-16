import SwiftUI

struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

extension View {
    @ViewBuilder
    func liquidGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let base = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            self.glassEffect(interactive ? base.interactive() : base, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay { shape.strokeBorder(.separator.opacity(0.45), lineWidth: 0.5) }
        }
        #else
        self.background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.separator.opacity(0.45), lineWidth: 0.5) }
        #endif
    }
}

struct CoverBackdrop: View {
    let image: CGImage?
    var height: CGFloat = 175

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
                .frame(height: height)
                .blur(radius: 22)
                .opacity(0.22)
                .clipped()
                .mask(LinearGradient(colors: [.black, .black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
    }
}

struct HeaderActionTile: View {
    let title: String
    let symbol: String
    var active = false
    var disabled = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                Text(title).font(.caption).lineLimit(1)
            }
            .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovered ? Color.primary.opacity(0.06) : .clear))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovered = $0 }
    }
}

struct FloatingResumeButton: View {
    let label: String
    let help: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: "play.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.accentColor.gradient, in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                .shadow(color: Color.accentColor.opacity(0.35), radius: 10, y: 4)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

struct AccentProgressBar: View {
    let value: Double

    var body: some View {
        let clamped = min(max(0, value), 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.12))
                Capsule()
                    .fill(Color.accentColor.gradient)
                    .frame(width: max(clamped > 0 ? 4 : 0, proxy.size.width * clamped))
            }
        }
        .frame(height: 4)
    }
}

struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: min(usedWidth, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

struct DownloadStatusIcon: View {
    let streaming: Bool
    let queued: Bool
    let downloaded: Bool
    let hasMissing: Bool
    let canDownload: Bool
    let onDownload: () -> Void

    var body: some View {
        if streaming {
            ProgressView().controlSize(.small).frame(width: 28, height: 28)
        } else if queued {
            Image(systemName: "clock").font(.system(size: 15)).foregroundStyle(.secondary)
                .frame(width: 28, height: 28).help("Queued for download")
        } else if downloaded {
            if hasMissing {
                Button(action: onDownload) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 16)).foregroundStyle(.orange)
                        .frame(width: 28, height: 28).contentShape(Circle())
                }.buttonStyle(.plain).help("Retry missing pages")
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 16))
                    .foregroundStyle(.secondary).frame(width: 28, height: 28).help("Downloaded")
            }
        } else if canDownload {
            Button(action: onDownload) {
                Image(systemName: "arrow.down.circle").font(.system(size: 16))
                    .foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Circle())
            }.buttonStyle(.plain).help("Download chapter")
        }
    }
}

struct CompactSearchField: View {
    let placeholder: String
    @Binding var text: String
    @Binding var active: Bool
    @FocusState private var focused: Bool

    var body: some View {
        if active || !text.isEmpty {
            HStack(spacing: 4) {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 176)
                    .focused($focused)
                Button { text = ""; active = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).help("Close search")
            }
        } else {
            Button { active = true; focused = true } label: {
                Image(systemName: "magnifyingglass").frame(width: 24, height: 24).contentShape(Circle())
            }.buttonStyle(.plain).foregroundStyle(.secondary).help(placeholder)
        }
    }
}
