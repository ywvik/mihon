import SwiftUI

enum TransitionKind: Hashable {
    case prev, next
}

struct ChapterInfo: Equatable {
    let id: URL
    let name: String
    let scanlator: String?
    let number: Double?
    let downloaded: Bool
}

enum TransitionLoadState: Equatable {
    case wait
    case loading
    case loaded
    case error(String)
}

struct ChapterTransition: Equatable {
    let kind: TransitionKind
    let from: ChapterInfo
    let to: ChapterInfo?
    let state: TransitionLoadState
    let gap: Int
    let manualLoad: Bool

    static func chapterGap(higher: Double?, lower: Double?) -> Int {
        guard let higher, let lower, higher >= 0, lower >= 0 else { return 0 }
        return max(0, Int(floor(higher)) - Int(floor(lower)) - 1)
    }

    static func prev(from: ChapterInfo, to: ChapterInfo?, state: TransitionLoadState,
                     manualLoad: Bool = false) -> ChapterTransition {
        ChapterTransition(kind: .prev, from: from, to: to, state: state,
                          gap: chapterGap(higher: from.number, lower: to?.number), manualLoad: manualLoad)
    }

    static func next(from: ChapterInfo, to: ChapterInfo?, state: TransitionLoadState,
                     manualLoad: Bool = false) -> ChapterTransition {
        ChapterTransition(kind: .next, from: from, to: to, state: state,
                          gap: chapterGap(higher: to?.number, lower: from.number), manualLoad: manualLoad)
    }

    var estimatedStripHeight: CGFloat {
        var height: CGFloat = 420
        let extraLines = (from.name.count / 45) + ((to?.name.count ?? 0) / 45)
        height += CGFloat(min(6, extraLines)) * 22
        if gap > 0 { height += 76 }
        switch state {
        case .loading: height += 64
        case .error: height += 88
        case .wait where manualLoad && to != nil: height += 56
        case .wait, .loaded: break
        }
        return height
    }
}

private struct TransitionActionButton: NSViewRepresentable {
    let title: String
    let symbol: String?
    let action: () -> Void

    final class Button: NSButton {
        var onPress: (() -> Void)?
        @objc func pressed() { onPress?() }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button(title: title, target: nil, action: #selector(Button.pressed))
        button.target = button
        button.bezelStyle = .rounded
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
        }
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        button.title = title
        button.onPress = action
    }
}

// Adapted from https://github.com/mihonapp/mihon
// Copyright Mihon contributors, Apache-2.0
struct ChapterTransitionView: View {
    let transition: ChapterTransition
    let background: ReaderBackground
    let paddedHorizontally: CGFloat
    let onRetry: () -> Void
    @Environment(\.colorScheme) private var systemScheme

    private var topLabel: String {
        transition.kind == .prev ? "Previous:" : "Finished:"
    }

    private var bottomLabel: String {
        transition.kind == .prev ? "Current:" : "Next:"
    }

    private var topChapter: ChapterInfo? {
        transition.kind == .prev ? transition.to : transition.from
    }

    private var bottomChapter: ChapterInfo? {
        transition.kind == .prev ? transition.from : transition.to
    }

    private var fallbackLabel: String {
        transition.kind == .prev ? "There’s no previous chapter" : "There’s no next chapter"
    }

    private var scheme: ColorScheme? {
        switch background {
        case .black, .gray: .dark
        case .white: .light
        case .auto: nil
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 24) {
                if let topChapter {
                    chapterBlock(header: topLabel, chapter: topChapter)
                } else {
                    noChapterCard(fallbackLabel)
                        .frame(maxWidth: .infinity)
                }

                if let bottomChapter {
                    if transition.gap > 0 {
                        gapWarningCard(transition.gap)
                            .frame(maxWidth: .infinity)
                    }
                    chapterBlock(header: bottomLabel, chapter: bottomChapter)
                } else if transition.state != .loading {
                    noChapterCard(fallbackLabel)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: 460, alignment: .leading)

            if transition.to != nil || transition.state == .loading {
                statusFooter
            }
        }
        .padding(.horizontal, paddedHorizontally)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(background == .white ? Color.black : background == .auto ? .primary : .white)
        .environment(\.colorScheme, scheme ?? systemScheme)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(transition.kind == .prev ? "Previous chapter transition" : "Next chapter transition")
    }

    @ViewBuilder
    private func chapterBlock(header: String, chapter: ChapterInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header)
                .font(.headline)
            titleText(for: chapter)
                .font(.system(size: 20, weight: .regular))
                .lineLimit(5)
                .fixedSize(horizontal: false, vertical: true)
            if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                Text(scanlator)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.top, 2)
            }
        }
    }

    private func titleText(for chapter: ChapterInfo) -> Text {
        if chapter.downloaded {
            return Text("\(Image(systemName: "checkmark.circle.fill")) \(chapter.name)")
        }
        return Text(chapter.name)
    }

    private func noChapterCard(_ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "info.circle")
                .foregroundStyle(.tint)
            Text(text)
                .font(.body)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.secondary.opacity(0.45), lineWidth: 1)
        )
    }

    private func gapWarningCard(_ count: Int) -> some View {
        let message = count == 1
            ? "Skipping 1 chapter, either the source is missing it or it has been filtered out"
            : "Skipping \(count) chapters, either the source is missing them or they have been filtered out"
        return HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.secondary.opacity(0.45), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusFooter: some View {
        switch transition.state {
        case .loading:
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading pages…")
                    .font(.body)
            }
            .padding(.top, 4)
        case .error(let message):
            VStack(spacing: 10) {
                Text("Failed to load pages: \(message)")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                TransitionActionButton(title: "Retry", symbol: "arrow.clockwise", action: onRetry)
                    .fixedSize()
            }
            .padding(.top, 4)
        case .wait where transition.manualLoad:
            TransitionActionButton(title: "Load Chapter", symbol: "arrow.down.circle", action: onRetry)
                .fixedSize()
                .padding(.top, 4)
        case .wait, .loaded:
            EmptyView()
        }
    }
}
