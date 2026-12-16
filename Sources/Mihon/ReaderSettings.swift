import SwiftUI

enum ReaderBackground: String, Codable, CaseIterable {
    case black = "Black", gray = "Gray", white = "White", auto = "Auto"
    var color: Color {
        switch self {
        case .black: .black
        case .gray: Color(white: 0.28)
        case .white: .white
        case .auto: Color(nsColor: .windowBackgroundColor)
        }
    }
}

enum ZoomStart: String, Codable, CaseIterable {
    case automatic = "Automatic", left = "Left", right = "Right", center = "Center"
}

enum WidePage: String, Codable, CaseIterable {
    case whole = "Show whole", split = "Split wide pages", rotate = "Rotate wide pages to fit"
}

enum PageTransitionAnimation: String, Codable, CaseIterable {
    case basic = "Basic"
    case flip = "Page flip"
    case flipLeft = "Page flip (left)"
    case flipRight = "Page flip (right)"
    case stackLeft = "Stack (left)"
    case stackRight = "Stack (right)"
    case stackUp = "Stack (up)"
    case stackDown = "Stack (down)"
    case cubeInside = "Cube (Inside)"
    case cubeOutside = "Cube (Outside)"
    case fade = "Fade"
    case fadeWhite = "Fade to white"
    case none = "None"
}

enum ZoneInversion: String, Codable, CaseIterable {
    case none = "None", horizontal = "Horizontal", vertical = "Vertical", both = "Both"
}

enum TapZones: String, Codable, CaseIterable {
    case standard = "Default", l = "L", kindlish = "Kindlish", edge = "Edge"
    case sides = "Right and Left", disabled = "Disabled"

    func turn(at point: CGPoint, layout: SeriesLayout, invert: ZoneInversion) -> Int {
        let x = invert == .horizontal || invert == .both ? 1 - point.x : point.x
        let y = invert == .vertical || invert == .both ? 1 - point.y : point.y
        let zones = self == .standard ? (layout.layout.isHorizontal ? TapZones.sides : .l) : self
        switch zones {
        case .l:
            if y < 0.33 { return -1 }
            if y >= 0.66 { return 1 }
            return x < 0.33 ? -1 : x >= 0.66 ? 1 : 0
        case .kindlish: return y < 0.33 ? 0 : x < 0.33 ? -1 : 1
        case .edge: return x < 0.33 || x >= 0.66 ? 1 : y >= 0.66 ? -1 : 0
        case .sides:
            let forward = layout.reversed ? -1 : 1
            return x < 0.33 ? -forward : x >= 0.66 ? forward : 0
        case .disabled, .standard: return 0
        }
    }
}

struct PageOptions: Codable, Equatable {
    var zones = TapZones.standard
    var inversion = ZoneInversion.none
    var crop = false
    var wide = WidePage.whole
    var invertSplit = false
    var flipRotation = false
}

struct ReaderSettings: Codable, Equatable {
    var background = ReaderBackground.black
    var paged = PageOptions()
    var strip = PageOptions()
    var sidePadding = 0
    var stripGap = 12
    var doubleTap = true
    var disableZoomOut = false
    var zoomStart = ZoomStart.automatic
    var pan = true
    var zoomWide = false
    var animate = true
    var pageTransitionAnimation: PageTransitionAnimation?
    var transitionAnimation: PageTransitionAnimation {
        get { pageTransitionAnimation ?? .basic }
        set { pageTransitionAnimation = newValue }
    }
    var skipFilteredChapters: Bool?
    var skipFiltered: Bool {
        get { skipFilteredChapters ?? true }
        set { skipFilteredChapters = newValue }
    }
    var skipDuplicates = false
    var markDuplicateReadChapters: Bool?
    var markDuplicateRead: Bool {
        get { markDuplicateReadChapters ?? false }
        set { markDuplicateReadChapters = newValue }
    }
    var alwaysShowChapterTransition: Bool?
    var alwaysShowTransition: Bool {
        get { alwaysShowChapterTransition ?? true }
        set { alwaysShowChapterTransition = newValue }
    }
    var flash = false
    var flashColor = FlashColor.black
    var flashDuration = 100
    var flashInterval = 1
    var showNumber = true
    var showMode = false
    var showZones = false
    var navigatorModes = Set<ReadingMode>()
    var navigatorLeft = false
    var navigatorHeight = 65
    var keepAwake = false
    var contextActions = true
    var tint = ReaderTint()

    func options(for layout: Layout) -> PageOptions { layout.isStrip ? strip : paged }
}

enum FlashColor: String, Codable, CaseIterable {
    case black = "Black", white = "White", both = "White and Black"
}

enum FilterBlend: String, Codable, CaseIterable {
    case normal = "Default", multiply = "Multiply", screen = "Screen", overlay = "Overlay"
    case lighten = "Dodge / Lighten", darken = "Burn / Darken"
    var mode: BlendMode {
        switch self {
        case .normal: .normal
        case .multiply: .multiply
        case .screen: .screen
        case .overlay: .overlay
        case .lighten: .lighten
        case .darken: .darken
        }
    }
}

struct ReaderTint: Codable, Equatable {
    var blend = FilterBlend.normal
    var enabled = false
    var red = 1.0
    var green = 0.7
    var blue = 0.3
    var alpha = 0.15
}

struct ReadingModePicker: View {
    @Binding var layout: SeriesLayout

    var body: some View {
        Picker("Reading mode", selection: $layout.mode) {
            ForEach(ReadingMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
        }
        if layout.layout.isHorizontal {
            Toggle("Two pages", isOn: Binding(get: { layout.layout == .double },
                                             set: { layout.layout = $0 ? .double : .single }))
        }
    }
}

struct ReaderSettingsSheet: View {
    @Bindable var model: LibraryModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Reader Settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding()
            ReaderPreferencesView(model: model, layout: $model.readerLayout, inReader: true)
        }.frame(width: 510, height: 466)
    }
}

struct ReaderPreferencesView: View {
    @Bindable var model: LibraryModel
    @Binding var layout: SeriesLayout
    var inReader = false
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $tab) {
                Text("Reading mode").tag(0)
                Text("General").tag(1)
                Text("Custom filter").tag(2)
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 18).padding(.top, 8)
            Form {
                switch tab {
                case 0: reading
                case 1: general
                default: filters
                }
            }.formStyle(.grouped).id(tab)
        }
    }

    @ViewBuilder private var reading: some View {
        Section(inReader && model.usesSeriesLayout ? "For this series" : "Default reading mode") {
            if inReader {
                Toggle("Remember layout for this series", isOn: $model.usesSeriesLayout)
            }
            ReadingModePicker(layout: $layout)
            if layout.layout == .double {
                Toggle("First page alone", isOn: $layout.soloCover)
                Stepper("Page gap · \(model.library.preferences.gap) pt", value: $model.library.preferences.gap, in: 0...40, step: 2)
            }
        }
        if !layout.layout.isStrip || !inReader {
            Section("Paged") {
                navigation($model.readerSettings.paged)
                Picker("Transition animation", selection: $model.readerSettings.transitionAnimation) {
                    ForEach(PageTransitionAnimation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Picker("Scale type", selection: $layout.scale) {
                    ForEach(Scale.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Zoom start position", selection: $model.readerSettings.zoomStart) {
                    ForEach(ZoomStart.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Automatically zoom into wide images", isOn: $model.readerSettings.zoomWide)
                Toggle("Pan before turning pages", isOn: $model.readerSettings.pan)
                images($model.readerSettings.paged)
            }
        }
        if layout.layout.isStrip || !inReader {
            Section("Long strip") {
                navigation($model.readerSettings.strip)
                Stepper("Side padding · \(model.readerSettings.sidePadding)%", value: $model.readerSettings.sidePadding, in: 0...25)
                if layout.layout == .gapped || !inReader {
                    Stepper("Gap between pages · \(model.readerSettings.stripGap) pt", value: $model.readerSettings.stripGap, in: 1...60)
                }
                images($model.readerSettings.strip)
                Toggle("Double-click to zoom", isOn: $model.readerSettings.doubleTap)
                Toggle("Disable zoom out", isOn: $model.readerSettings.disableZoomOut)
            }
        }
    }

    @ViewBuilder private func navigation(_ options: Binding<PageOptions>) -> some View {
        Picker("Tap zones", selection: options.zones) {
            ForEach(TapZones.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if options.wrappedValue.zones != .disabled {
            Picker("Invert tap zones", selection: options.inversion) {
                ForEach(ZoneInversion.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
    }

    @ViewBuilder private func images(_ options: Binding<PageOptions>) -> some View {
        Toggle("Crop borders", isOn: options.crop)
        Picker("Wide pages", selection: options.wide) {
            ForEach(WidePage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if options.wrappedValue.wide == .split {
            Toggle("Invert split page placement", isOn: options.invertSplit)
        } else if options.wrappedValue.wide == .rotate {
            Toggle("Flip orientation of rotated pages", isOn: options.flipRotation)
        }
    }

    @ViewBuilder private var general: some View {
        Section("Display") {
            Picker("Background color", selection: $model.readerSettings.background) {
                ForEach(ReaderBackground.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Show page number when controls are hidden", isOn: $model.readerSettings.showNumber)
            Toggle("Show reading mode on opening", isOn: $model.readerSettings.showMode)
            Toggle("Show tap zones on opening", isOn: $model.readerSettings.showZones)
            Toggle("Keep screen on while reading", isOn: $model.readerSettings.keepAwake)
            Toggle("Show page actions on right-click", isOn: $model.readerSettings.contextActions)
            Toggle("Animate page transitions", isOn: $model.readerSettings.animate)
            Stepper("Auto turn delay · \(model.library.preferences.seconds) seconds", value: $model.library.preferences.seconds, in: 2...120)
        }
        Section("Chapter navigation") {
            Toggle("Always show chapter transition", isOn: $model.readerSettings.alwaysShowTransition)
            Toggle("Skip filtered chapters", isOn: $model.readerSettings.skipFiltered)
            Toggle("Skip duplicate chapters", isOn: $model.readerSettings.skipDuplicates)
                .help("Prefer the current translation group when a chapter has several releases.")
            Toggle("Mark duplicate read chapters as read", isOn: $model.readerSettings.markDuplicateRead)
                .help("Automatically mark other uploads of the same chapter number as read.")
            Toggle("Skip completed chapters", isOn: Binding(get: { model.library.preferences.skipCompleted == true },
                                                            set: { model.library.preferences.skipCompleted = $0 }))
        }
        Section("E-Ink") {
            Toggle("Flash on page change", isOn: $model.readerSettings.flash)
            if model.readerSettings.flash {
                Stepper("Duration · \(model.readerSettings.flashDuration) ms", value: $model.readerSettings.flashDuration,
                        in: 100...1500, step: 100)
                Stepper("Pages per flash · \(model.readerSettings.flashInterval)", value: $model.readerSettings.flashInterval,
                        in: 1...10)
                Picker("Flash with", selection: $model.readerSettings.flashColor) {
                    ForEach(FlashColor.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
        }
        Section("Use vertical chapter navigator in") {
            ForEach(ReadingMode.allCases, id: \.self) { mode in
                Toggle(mode.rawValue, isOn: Binding(
                    get: { model.readerSettings.navigatorModes.contains(mode) },
                    set: { enabled in
                        if enabled { model.readerSettings.navigatorModes.insert(mode) }
                        else { model.readerSettings.navigatorModes.remove(mode) }
                    }))
            }
            if !model.readerSettings.navigatorModes.isEmpty {
                Toggle("Place navigator on the left", isOn: $model.readerSettings.navigatorLeft)
                Stepper("Height · \(model.readerSettings.navigatorHeight)%", value: $model.readerSettings.navigatorHeight,
                        in: 65...100, step: 5)
            }
        }
    }

    @ViewBuilder private var filters: some View {
        Section {
            Toggle("Grayscale", isOn: Binding(get: { model.library.preferences.grayscale == true },
                                               set: { model.library.preferences.grayscale = $0 }))
            Toggle("Inverted", isOn: Binding(get: { model.library.preferences.invert == true },
                                              set: { model.library.preferences.invert = $0 }))
            Slider(value: Binding(get: { model.library.preferences.brightness ?? 0 },
                                  set: { model.library.preferences.brightness = $0 }), in: -0.75...0.75) {
                Text("Brightness")
            }
            Button("Reset filters") {
                model.library.preferences.grayscale = false
                model.library.preferences.invert = false
                model.library.preferences.brightness = 0
                model.readerSettings.tint = ReaderTint()
            }
            Toggle("Custom color filter", isOn: $model.readerSettings.tint.enabled)
            if model.readerSettings.tint.enabled {
                Slider(value: $model.readerSettings.tint.red) { Text("Red") }
                Slider(value: $model.readerSettings.tint.green) { Text("Green") }
                Slider(value: $model.readerSettings.tint.blue) { Text("Blue") }
                Slider(value: $model.readerSettings.tint.alpha) { Text("Opacity") }
                Picker("Blend mode", selection: $model.readerSettings.tint.blend) {
                    ForEach(FilterBlend.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
        }
    }
}
