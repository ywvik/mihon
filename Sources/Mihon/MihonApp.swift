import SwiftUI

@main
struct MihonApp: App {
    @State private var model = LibraryModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Mihon", id: "library") {
            Group {
                if model.privacy.locked { LockedLibrary(privacy: model.privacy) }
                else { RootView(model: model) }
            }
            .frame(minWidth: 760, minHeight: 510)
            .onAppear {
                delegate.model = model
                NSApp.setActivationPolicy(.regular)
                NSApp.activate()
                model.refreshIfDue()
            }
            .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in
                model.refreshIfDue()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in
                model.privacy.lock()
            }
            .onChange(of: model.privacy.locked) {
                if model.privacy.locked { model.autoplay = false }
            }
            .onOpenURL { url in
                guard !model.privacy.locked else { return }
                if url.isFileURL { model.add([url]) }
                else if let address = try? ExtensionStore.address(url.absoluteString) {
                    model.close()
                    model.shelf = .extensions
                    model.extensions.section = .stores
                    model.extensions.storeAddress = address
                }
            }
            .preferredColorScheme(model.scheme)
        }
        .defaultSize(width: 1160, height: 820)
        .commands {
            if !model.privacy.locked { ReaderCommands(model: model) }
        }

        Settings {
            if model.privacy.locked { LockedLibrary(privacy: model.privacy).frame(width: 460, height: 320) }
            else { SettingsView(model: model).preferredColorScheme(model.scheme) }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: LibraryModel?
    func applicationWillTerminate(_ notification: Notification) {
        model?.pauseDownloads()
        model?.extensions.stop()
        model?.save()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension LibraryModel {
    var scheme: ColorScheme? {
        switch library.preferences.appearance {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard active != nil, NSApp.keyWindow == NSApp.mainWindow, NSApp.keyWindow?.attachedSheet == nil,
              !(NSApp.keyWindow?.firstResponder is NSTextView),
              event.modifierFlags.intersection([.control, .command, .option]).isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 123, 124:
            arrow(right: event.keyCode == 124, skipChapter: shift)
        case 49: turn(shift ? -1 : 1)
        case 116: turn(-1)
        case 121: turn(1)
        case 115: go(0)
        case 119: go((document?.pages.count ?? 1) - 1)
        case 53:
            if immersive { immersive = false } else { close() }
        default: return false
        }
        return true
    }
}

struct ReaderCommands: Commands {
    @Bindable var model: LibraryModel
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Extensions…") { model.close(); model.shelf = .extensions }.keyboardShortcut("e", modifiers: [.command, .shift])
            Button("Add Manga…") { model.choose() }.keyboardShortcut("o")
            Button("Back to Library") {
                model.close()
                model.shelf = .library
                model.selectedSeries = nil
                model.query = ""
            }.keyboardShortcut("l")
            Button("Continue Reading") {
                if let recent = model.recentSeries.first { model.open(recent.id) }
            }.keyboardShortcut("r", modifiers: [.shift, .command]).disabled(model.recentSeries.isEmpty)
            Button("Check for New Chapters") { model.checkUpdates() }
                .keyboardShortcut("r").disabled(!model.canCheck)
            Divider()
            Toggle("Incognito Reading", isOn: $model.incognito).keyboardShortcut("i", modifiers: [.command, .shift])
            if model.privacy.enabled {
                Button("Lock Mihon") { model.privacy.lock() }.keyboardShortcut("k", modifiers: [.shift, .command])
            }
            Button("Downloads…") { model.showDownloads = true }
                .keyboardShortcut("j").disabled(model.library.queue?.isEmpty != false)
            Button("Back Up Library…") { model.backup() }
            Button("Restore Library…") { model.restore() }
            Button("Import Android Backup…") { model.importAndroidBackup() }.disabled(model.importing)
        }
        CommandMenu("Reader") {
            Group {
                Button("Next Spread") { model.turn(1) }.keyboardShortcut(.space, modifiers: [])
                Button("Previous Spread") { model.turn(-1) }.keyboardShortcut(.space, modifiers: .shift)
                Button("Next Chapter") { model.chapter(1) }.keyboardShortcut("]")
                Button("Previous Chapter") { model.chapter(-1) }.keyboardShortcut("[")
                Button("Page Overview") { model.showPages = true }.keyboardShortcut("t")
                Button("Go to Page…") { model.jump = true }.keyboardShortcut("g")
                Button("Toggle Bookmark") { model.bookmark(model.page) }.keyboardShortcut("b")
                Button("Show Chapters") { model.showChapters.toggle() }.keyboardShortcut("i")
                Divider()
                ForEach(Array(Layout.allCases.enumerated()), id: \.offset) { index, layout in
                    Button(layout.rawValue) { model.readerLayout.layout = layout }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
                Toggle("Remember Layout for This Series", isOn: $model.usesSeriesLayout)
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Reverse Direction") { model.readerLayout.rtl.toggle() }.keyboardShortcut("d", modifiers: [.command, .shift])
                Button("Shift Page Pairing") { model.readerLayout.soloCover.toggle() }.keyboardShortcut("p", modifiers: [.command, .shift])
                Divider()
                Button("Zoom In") { model.magnify(1.2) }.keyboardShortcut("=")
                Button("Zoom Out") { model.magnify(1 / 1.2) }.keyboardShortcut("-")
                Button("Reset Zoom") { model.zoom = 1 }.keyboardShortcut("0")
                Button("Hide or Show Controls") { model.immersive.toggle() }.keyboardShortcut("h", modifiers: [.command, .shift])
            }
            .disabled(model.active == nil)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { model.showHelp = true }.keyboardShortcut("/", modifiers: .command)
        }
    }
}

struct RootView: View {
    @Bindable var model: LibraryModel
    @State private var monitor: Any?
    @State private var dragging = false

    var body: some View {
        ZStack {
            if let book = model.document, let item = model.current {
                ReaderView(model: model, item: item, document: book)
                    .id(item.id)
            } else {
                LibraryView(model: model)
            }
            if model.loading || model.importing {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(model.loading ? "Opening manga…" : "Scanning library…")
                    if model.loading { Button("Cancel") { model.close() } }
                }
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            if dragging {
                RoundedRectangle(cornerRadius: 16).strokeBorder(.tint, style: .init(lineWidth: 4, dash: [10]))
                    .padding().allowsHitTesting(false)
            }
        }
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                model.handleKey(event) ? nil : event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            model.save()
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            model.add(files)
            return !files.isEmpty
        } isTargeted: { dragging = $0 }
        .alert("Mihon", isPresented: Binding(get: { model.error != nil }, set: { _ in model.error = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.error ?? "") }
        .sheet(isPresented: $model.showDownloads) { DownloadList(model: model) }
        .sheet(isPresented: $model.showHelp) { ShortcutView() }
    }
}

struct ShortcutView: View {
    @Environment(\.dismiss) var dismiss
    private let shortcuts = [
        ("Downloads", "⌘ J"), ("Toggle incognito reading", "⇧ ⌘ I"), ("Add manga or folders", "⌘ O"), ("Extensions", "⇧ ⌘ E"), ("Back to library", "⌘ L"), ("Continue reading", "⇧ ⌘ R"), ("Check library for updates", "⌘ R"),
        ("Turn in reading direction", "←  /  →"), ("Next or previous spread", "Space  /  ⇧ Space"),
        ("Next or previous chapter", "⌘ ]  /  ⌘ ["), ("First or last page", "Home  /  End"),
        ("Page overview", "⌘ T"), ("Go to page", "⌘ G"), ("Toggle bookmark", "⌘ B"), ("Chapters and bookmarks", "⌘ I"),
        ("Two pages, single, continuous", "⌘ 1  /  2  /  3"), ("Reverse reading direction", "⇧ ⌘ D"),
        ("Remember series layout", "⇧ ⌘ L"), ("Shift page pairing", "⇧ ⌘ P"), ("Zoom in, out, reset", "⌘ =  /  −  /  0"),
        ("Hide controls", "⇧ ⌘ H"), ("Full screen", "⌃ ⌘ F"), ("Keyboard shortcuts", "⌘ /"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard Shortcuts").font(.title2.bold())
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(shortcuts, id: \.0) { row in
                        HStack {
                            Text(row.0)
                            Spacer()
                            Text(row.1).font(.system(.body, design: .rounded).weight(.semibold))
                        }
                    }
                }.padding(.trailing, 10)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 450, height: 465)
    }
}

struct SettingsView: View {
    @Bindable var model: LibraryModel
    var body: some View {
        TabView {
            Form {
                Section("General") {
                    Picker("Appearance", selection: $model.library.preferences.appearance) {
                        ForEach(Appearance.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Check library while Mihon is open", selection: $model.library.preferences.checkHours) {
                        Text("Manually").tag(0)
                        Text("Hourly").tag(1)
                        Text("Every 6 hours").tag(6)
                        Text("Daily").tag(24)
                    }
                    Picker("Download ahead while reading followed series",
                           selection: Binding(get: { model.library.preferences.downloadAhead ?? 0 },
                                              set: { model.library.preferences.downloadAhead = $0 })) {
                        Text("Off").tag(0)
                        Text("1 chapter").tag(1)
                        Text("2 chapters").tag(2)
                        Text("5 chapters").tag(5)
                    }
                    Toggle("Lock Mihon at launch and when the display sleeps", isOn: Binding(
                        get: { model.privacy.enabled }, set: { model.privacy.setEnabled($0) }
                    ))
                    if let message = model.privacy.message { Text(message).foregroundStyle(.orange) }
                    if model.privacy.enabled {
                        Text("Unlock with Touch ID or your Mac login password. Files and backups stay accessible in Finder.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Toggle("Back up the library daily", isOn: Binding(
                        get: { model.library.preferences.dailyBackups == true },
                        set: { model.library.preferences.dailyBackups = $0; model.backupIfDue() }
                    ))
                    if model.library.preferences.dailyBackups == true {
                        Text("Keeps seven local backups while Mihon is open. Books and extensions are excluded.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if FileManager.default.fileExists(atPath: model.backups.path) {
                        Button("Show Daily Backups in Finder") { NSWorkspace.shared.open(model.backups) }
                    }
                    ForEach(model.library.folders, id: \.self) { folder in
                        HStack {
                            Text(folder.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Stop Watching") { model.library.folders.removeAll { $0 == folder } }
                        }
                    }
                }
            }.formStyle(.grouped).tabItem { Label("General", systemImage: "gearshape") }
            Form {
                Section("Reader") {
                    Picker("Layout", selection: $model.library.preferences.layout) {
                        ForEach(Layout.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Scaling", selection: $model.library.preferences.scale) {
                        ForEach(Scale.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Read right to left", isOn: $model.library.preferences.rtl)
                    Toggle("Show first page alone", isOn: $model.library.preferences.soloCover)
                    Toggle("Light page background", isOn: $model.library.preferences.paper)
                    DisplayFilters(model: model)
                    Stepper("Page gap · \(model.library.preferences.gap) pt", value: $model.library.preferences.gap, in: 0...40, step: 2)
                    Stepper("Auto turn · \(model.library.preferences.seconds) seconds", value: $model.library.preferences.seconds, in: 2...120)
                }
            }.formStyle(.grouped).tabItem { Label("Reader", systemImage: "book") }
            ExtensionSettings(model: model)
                .tabItem { Label("Extensions", systemImage: "puzzlepiece.extension") }
        }.frame(width: 510, height: 350)
    }
}

private struct ExtensionSettings: View {
    @Bindable var model: LibraryModel
    @AppStorage("hideMatureExtensions") private var hideMature = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Sources") {
                Toggle("Hide mature sources", isOn: $hideMature)
                Button("Manage Repositories…") {
                    model.close()
                    model.shelf = .extensions
                    model.extensions.section = .stores
                    dismiss()
                }
            }
            Section {
                LabeledContent("Suwayomi", value: ExtensionRuntime.version)
                if model.extensions.api != nil {
                    Button("Stop Helper") { model.extensions.stop() }.disabled(model.extensions.busy)
                }
                Link("View source and license", destination: URL(string: "https://github.com/Suwayomi/Suwayomi-Server")!)
            } header: { Text("Extension Helper") } footer: {
                Text("The helper runs locally when you use extensions. Offline reading works without it.")
            }
        }.formStyle(.grouped)
    }
}
