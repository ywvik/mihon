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
                .liquidGlass(in: Capsule(), interactive: true, tint: .accentColor)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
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
