import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsView: View {
    @Bindable var model: LibraryModel
    @Bindable var center: ExtensionCenter
    @State private var searching = false
    @State private var initialSearchQuery = ""
    @State private var filter = ""
    @State private var language = ""
    @State private var installedOnly = false
    @AppStorage(ContentFilter.key) private var contentFilter = ContentFilter.initial
    @State private var confirmation: Confirmation?

    private struct Confirmation: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let button: String
        let action: () -> Void
    }

    @State private var showFilters = false
    @State private var showSearch = false
    @State private var migrating: FollowedSeries?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let api = center.api {
                    browse(api)
                } else if center.busy {
                    ProgressView("Starting extensions…")
                } else {
                    helperSetup
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .disabled(center.busy && !center.addingStore)
            if let work = center.work {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(work).font(.callout)
                    Button("Cancel") { center.cancel() }.controlSize(.small)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .liquidGlass(in: Capsule())
                .padding(.bottom, 12)
            } else if let status = center.status {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .liquidGlass(in: Capsule())
                    .padding(.bottom, 12)
            }
        }
        .onAppear {
            if center.runtime.installed && center.api == nil { center.start() }
            consumePendingGlobalSearch()
        }
        .onChange(of: center.api != nil) { consumePendingGlobalSearch() }
        .onChange(of: model.pendingGlobalSearch) { consumePendingGlobalSearch() }
        .onChange(of: contentFilter) {
            center.status = nil
            if let source = center.source, !contentFilter.allows(source.contentWarning, installed: true) {
                center.backToSources()
            }
        }
        .onChange(of: center.section) {
            clearFilters()
            showSearch = false
            showFilters = false
        }
        .alert("Extensions", isPresented: Binding(get: { center.error != nil && (!center.addingStore || center.api == nil) },
                                                  set: { _ in center.error = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(center.error ?? "") }
        .alert(confirmation?.title ?? "", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { item in
            Button(item.button) { item.action() }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.message) }
    }

    private var helperSetup: some View {
        ContentUnavailableView {
            Label("Manga Extensions", systemImage: "puzzlepiece.extension")
        } description: {
            Text("Browse and read from compatible Mihon sources. Suwayomi runs locally on this Mac and stops when you quit Mihon.")
            if !center.runtime.installed {
                Text("The one-time download is about 330 MB. No Android SDK or separate Java installation is required.")
            }
        } actions: {
            Button(center.runtime.installed ? "Start Extensions" : "Download & Enable Extensions") {
                center.start(install: !center.runtime.installed)
            }.buttonStyle(.borderedProminent)
            Link("About Suwayomi", destination: URL(string: "https://github.com/Suwayomi/Suwayomi-Server")!)
        }
    }

    private func browse(_ api: ExtensionAPI) -> some View {
        VStack(spacing: 0) {
            if center.section != .stores && !(center.section == .sources && center.source != nil) {
                browseHeader(api)
            }
            Group {
                switch center.section {
                case .extensions: packages(api)
                case .sources:
                    if let source = center.source, contentFilter.allows(source.contentWarning, installed: true) {
                        SourceView(model: model, center: center, source: source, api: api)
                    } else { sources(api) }
                case .migrate: migration
                case .stores: ExtensionStoresView(center: center)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $searching, onDismiss: { initialSearchQuery = "" }) {
            SourceSearch(model: model, api: api, sources: visibleSources, initialQuery: initialSearchQuery)
        }
        .sheet(item: $migrating) { entry in
            SourceSearch(model: model, api: api, sources: visibleSources, replacing: entry)
        }
    }

    @ViewBuilder private func browseHeader(_ api: ExtensionAPI) -> some View {
        HStack(spacing: 12) {
            Picker("Section", selection: Binding(
                get: { center.section },
                set: { tab in
                    if tab == .extensions { center.showExtensions() }
                    else {
                        if tab == .sources && center.section == .sources { center.backToSources() }
                        center.section = tab
                    }
                    center.status = nil
                }
            )) {
                ForEach(ExtensionCenter.Section.tabs, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)

            Spacer()

            if showSearch {
                TextField("Search extensions", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                    .focused($searchFocused)
                Button { showSearch = false; filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
            } else if center.section == .sources {
                Button { searching = true } label: {
                    Label("Search Sources", systemImage: "magnifyingglass")
                }
                .help("Search across all sources")
                .disabled(visibleSources.isEmpty)
                Button { showFilters = true } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                }
                .help("Filter sources")
                .accessibilityLabel("Filter sources")
            } else if center.section == .extensions {
                Button { showSearch = true; searchFocused = true } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("Search extensions")
                .accessibilityLabel("Search extensions")
                Menu {
                    Button("Filter") { showFilters = true }
                    Button("Extension stores") { center.manageStores() }
                    Divider()
                    Button("Refresh") { center.refreshStores() }
                    Button("Install from File…") { chooseFile(api) }
                    Button("Stop Extension Helper") { model.pauseDownloads(); center.stop() }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("More options").accessibilityLabel("More options")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .popover(isPresented: $showFilters, arrowEdge: .bottom) { filters }
        Divider()
    }

    private var filters: some View {
        let languages = center.section == .extensions ? center.catalog.map(\.lang) : center.sources.map(\.lang)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Filter").font(.headline)
            Picker("Language", selection: $language) {
                Text("All languages").tag("")
                ForEach(Set(languages).sorted(), id: \.self) { code in
                    Text(languageName(code)).tag(code)
                }
            }
            if center.section == .extensions {
                Toggle("Installed only", isOn: $installedOnly)
            } else {
                TextField("Filter by source name", text: $filter).textFieldStyle(.roundedBorder)
            }
            ContentFilterPicker(filter: $contentFilter)
            HStack {
                Button("Clear Filters") { clearFilters() }
                Spacer()
                Button("Done") { showFilters = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 302)
    }

    private func consumePendingGlobalSearch() {
        guard center.api != nil, let pending = model.pendingGlobalSearch, !pending.isEmpty else { return }
        model.pendingGlobalSearch = nil
        center.section = .sources
        center.backToSources()
        initialSearchQuery = pending
        searching = true
    }

    private func openSource(_ source: MangaSource, latest: Bool = false) {
        model.library.lastUsedSource = source.id
        center.browse(source, latest: latest)
    }

    private func clearFilters() {
        filter = ""
        language = ""
        installedOnly = false
    }

    private func languageName(_ code: String) -> String {
        code == "all" ? "Multi" : Locale.current.localizedString(forLanguageCode: code) ?? code.uppercased()
    }

    private var visibleSources: [MangaSource] {
        center.sources.filter { source in
            (language.isEmpty || language == source.lang) && contentFilter.allows(source.contentWarning, installed: true)
                && (filter.isEmpty || source.name.localizedCaseInsensitiveContains(filter))
        }
    }

    @ViewBuilder private var migration: some View {
        let titles = model.library.following
        if titles.isEmpty || visibleSources.isEmpty {
            ContentUnavailableView {
                Label(titles.isEmpty ? "No followed series" : "No available sources", systemImage: "arrow.right.arrow.left")
            } description: {
                Text("Follow a series and install its new source to migrate your reading progress.")
            } actions: {
                Button("Browse Extensions") { center.showExtensions() }
            }
        } else {
            let groups = Dictionary(grouping: titles, by: \.source)
            List {
                ForEach(groups.keys.sorted(), id: \.self) { name in
                    Section(name) {
                        ForEach(groups[name] ?? []) { entry in
                            Button { migrating = entry } label: {
                                HStack {
                                    Text(entry.manga.title)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }.padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func packages(_ api: ExtensionAPI) -> some View {
        let catalog = center.catalog
        let matches = catalog.filter { item in
            (!installedOnly || item.isInstalled) && (language.isEmpty || item.lang == language)
                && (item.isInstalled || contentFilter.allows(item.contentWarning))
                && (filter.isEmpty || item.name.localizedCaseInsensitiveContains(filter) || item.id.localizedCaseInsensitiveContains(filter))
        }
        return VStack(spacing: 0) {
            if let store = center.selectedStore {
                HStack {
                    Button { center.manageStores() } label: { Image(systemName: "arrow.left") }.buttonStyle(.plain)
                        .help("Back to extension stores")
                    Text(store.name).font(.headline)
                    Text("\(matches.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("All Extensions") { center.showExtensions(); clearFilters() }
                }.padding(.horizontal, 18).padding(.vertical, 10)
            }
            if catalog.isEmpty {
                ContentUnavailableView {
                    Label("No extensions available", systemImage: "puzzlepiece.extension")
                } actions: {
                    Button { center.manageStores() } label: { Label("Extension stores", systemImage: "gearshape") }
                    if !center.stores.isEmpty { Button("Refresh") { center.refreshStores() } }
                }
            } else if matches.isEmpty { noMatches }
            else {
                let languages = Set(matches.map(\.lang))
                let labels = Dictionary(uniqueKeysWithValues: languages.map { ($0, languageName($0)) })
                let groups = Dictionary(grouping: matches) { item in
                    item.isInstalled ? (item.hasUpdate ? "Updates" : "Installed") : labels[item.lang, default: item.lang]
                }
                let first = ["Updates", "Installed", "Multi"]
                let names = first.filter { groups[$0] != nil } + groups.keys.filter { !first.contains($0) }.sorted()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(names, id: \.self) { name in
                            Text(name).font(.callout.bold()).foregroundStyle(.secondary).padding(.vertical, 12)
                            ForEach(groups[name] ?? []) { item in
                                packageRow(item, api: api)
                            }
                        }
                    }.padding(.horizontal, 18)
                }.id(center.selectedStore?.id)
            }
        }
    }

    private func packageRow(_ item: SourceExtension, api: ExtensionAPI) -> some View {
        HStack(spacing: 12) {
            ExtensionIcon(package: item.pkgName, api: api)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.headline)
                Text([item.lang.uppercased(), item.versionName, repoName(item), item.isObsolete ? "Obsolete" : ""]
                    .filter { !$0.isEmpty }.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if item.hasUpdate { Button("Update") { confirm(item, .update) } }
            if item.isInstalled {
                openButton(item)
                Button("Uninstall") { confirm(item, .uninstall) }
            } else {
                Button { confirm(item, .install) } label: {
                    Image(systemName: "arrow.down.to.line").font(.title3).frame(width: 30, height: 30).contentShape(Circle())
                }
                    .buttonStyle(.plain).help("Install \(item.name)").accessibilityLabel("Install \(item.name)")
            }
        }.padding(.vertical, 9)
    }

    @ViewBuilder private func openButton(_ item: SourceExtension) -> some View {
        let registered = center.sources(for: item)
        let available = registered.filter { contentFilter.allows($0.contentWarning, installed: true) }
        if let website = available.first?.website {
            Link(destination: website) { Image(systemName: "globe") }
                .help("Open website").accessibilityLabel("Open website")
        }
        if available.count == 1, let only = available.first {
            Button("Open") { openSource(only) }
        } else if !available.isEmpty {
            Menu("Open") {
                ForEach(available) { option in
                    Button("\(option.name) · \(option.lang.uppercased())") { openSource(option) }
                }
            }.fixedSize()
        } else {
            Text(registered.isEmpty ? "No sources" : "Hidden by filter").foregroundStyle(.secondary)
        }
    }

    private func sources(_ api: ExtensionAPI) -> some View {
        let pins = model.library.pinnedSources ?? []
        let lastUsed = model.library.lastUsedSource.flatMap { id in visibleSources.first { $0.id == id } }
        let groups = Dictionary(grouping: visibleSources) { pins.contains($0.id) ? "Pinned" : languageName($0.lang) }
        let names = (groups["Pinned"] == nil ? [] : ["Pinned"]) + groups.keys.filter { $0 != "Pinned" }.sorted()
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let lastUsed, language.isEmpty && filter.isEmpty {
                    Text("Last used").font(.callout.bold()).foregroundStyle(.secondary)
                    sourceRow(lastUsed, api: api, pins: pins)
                }
                if language.isEmpty && filter.isEmpty {
                    Text("Other").font(.callout.bold()).foregroundStyle(.secondary)
                        .padding(.top, lastUsed == nil ? 0 : 6)
                    Button { model.choose() } label: {
                        Label("Local source", systemImage: "folder").padding(.vertical, 4).contentShape(Rectangle())
                    }
                    Button { model.shelf = .browse } label: {
                        Label("Catalogs", systemImage: "globe").padding(.vertical, 4).contentShape(Rectangle())
                    }
                }
                if visibleSources.isEmpty {
                    if !center.sources.isEmpty {
                        Button("Filter sources") { showFilters = true }
                    }
                    if !filter.isEmpty || !language.isEmpty { Button("Clear Filters") { clearFilters() } }
                    Button("Browse Extensions") { center.showExtensions() }
                }
                ForEach(names, id: \.self) { name in
                    Text(name).font(.callout.bold()).foregroundStyle(.secondary).padding(.top, 10)
                    ForEach(groups[name] ?? []) { source in
                        sourceRow(source, api: api, pins: pins)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(18)
            .padding(.bottom, model.library.displayOptions.interfaceStyle == .floatingDock ? 60 : 0)
        }
    }

    private func sourceRow(_ source: MangaSource, api: ExtensionAPI, pins: Set<String>) -> some View {
        HStack(spacing: 16) {
            Button { openSource(source) } label: {
                HStack(spacing: 12) {
                    ExtensionIcon(package: source.package.pkgName, api: api)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(source.name).font(.headline)
                        Text(languageName(source.lang)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }
            if source.supportsLatest {
                Button("Latest") { openSource(source, latest: true) }.foregroundStyle(.tint)
            }
            Button {
                var updated = pins
                if !updated.insert(source.id).inserted { updated.remove(source.id) }
                model.library.pinnedSources = updated
            } label: {
                Image(systemName: pins.contains(source.id) ? "pin.fill" : "pin")
                    .frame(width: 28, height: 28).contentShape(Circle())
            }
            .help("Pin source")
        }.padding(.vertical, 8)
    }

    private var noMatches: some View {
        ContentUnavailableView {
            Label("No matches", systemImage: "magnifyingglass")
        } actions: {
            if !filter.isEmpty || !language.isEmpty || (center.section == .extensions && installedOnly) {
                Button("Clear Filters") { filter = ""; language = ""; installedOnly = false }
            } else if !center.catalog.isEmpty {
                Text("Check the allowed content warnings.").foregroundStyle(.secondary)
                Button("Filter") { showFilters = true }
            } else {
                Button("Extension stores") { center.manageStores() }
            }
        }
    }

    private func repoName(_ item: SourceExtension) -> String {
        center.stores.first { $0.id == item.storeIndexUrl }?.name ?? item.storeIndexUrl ?? "Local file"
    }

    private func confirm(_ item: SourceExtension, _ action: ExtensionAPI.Action) {
        let verb = action.rawValue.capitalized
        let message = action == .uninstall ? "Your downloaded chapters will stay in the library." :
            "\(repoName(item))\n\(item.pkgName)\n\nExtensions run third-party code with your Mac account’s permissions. Only install code you trust."
        confirmation = Confirmation(title: "\(verb) \(item.name)?", message: message, button: verb) {
            center.change(item, action: action)
        }
    }

    private func chooseFile(_ api: ExtensionAPI) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["apk", "jar"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let match = center.packages.first(where: { $0.matchesAPK(url) }) {
            confirmation = Confirmation(title: "Use the repository version of \(match.name)?",
                message: "The filename matches \(match.pkgName) in \(repoName(match)). Its desktop package avoids APK conversion. This runs third-party code with your account’s permissions.",
                button: match.isInstalled ? "Show Installed" : "Install from Repository") {
                    if match.isInstalled {
                        center.showExtensions()
                        installedOnly = true
                    } else { center.change(match, action: .install) }
                }
            return
        }
        confirmation = Confirmation(title: "Install \(url.lastPathComponent)?",
            message: "This runs third-party code with your Mac account’s permissions. Only install files you trust.", button: "Install") {
            center.run("Installing extension…") {
                do { try await api.installFile(url) }
                catch {
                    throw ReadingError("Could not install this file. Some APKs cannot run on macOS. Try the extension’s repository or its compatible JAR file.")
                }
                try await center.reload(api)
                center.backToSources()
                center.section = .sources
            }
        }
    }
}
