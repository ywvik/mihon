import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsView: View {
    @Bindable var model: LibraryModel
    @Bindable var center: ExtensionCenter
    @State private var searching = false
    @State private var filter = ""
    @State private var language = ""
    @State private var installedOnly = false
    @AppStorage("hideMatureExtensions") private var safeOnly = true
    @State private var confirmation: Confirmation?

    private struct Confirmation: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let button: String
        let action: () -> Void
    }

    var body: some View {
        VStack(spacing: 0) {
            if let api = center.api {
                HStack {
                    if center.sections.count > 1 {
                        Picker("Extensions", selection: $center.visibleSection) {
                            ForEach(center.sections, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 400)
                    } else {
                        Text("Repositories").font(.headline)
                    }
                    Spacer()
                    Button {
                        center.run("Refreshing repositories…") {
                            try await center.reload(api, refresh: true)
                            center.status = "\(center.packages.count) extensions · \(center.packages.filter(\.hasUpdate).count) updates"
                        }
                    } label: { Image(systemName: "arrow.clockwise") }.help("Check for updates")
                    Menu {
                        Button("Install from File…") { chooseFile(api) }
                        Toggle("Hide mature sources", isOn: $safeOnly)
                        Divider()
                        Button("Stop Extension Helper") { model.pauseDownloads(); center.stop() }
                    } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                }.padding(16).disabled(center.busy)
                Divider()
                Group {
                    switch center.visibleSection {
                    case .stores: repositories
                    case .extensions: packages(api)
                    case .sources:
                        if let source = center.source {
                            SourceView(model: model, center: center, source: source, api: api)
                        } else { sources(api) }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).disabled(center.busy)
            } else {
                ContentUnavailableView {
                    Label("Manga Extensions", systemImage: "puzzlepiece.extension")
                } description: {
                    Text("Browse and read from compatible Mihon sources. Suwayomi runs locally on this Mac and stops when you quit Mihon.")
                    if !center.runtime.installed {
                        Text("The one-time helper download is about 330 MB. No Android SDK or separate Java installation is required.")
                    }
                } actions: {
                    Button(center.runtime.installed ? "Start Extensions" : "Download & Enable Extensions") {
                        center.start(install: !center.runtime.installed)
                    }.buttonStyle(.borderedProminent).disabled(center.busy)
                    Link("About Suwayomi", destination: URL(string: "https://github.com/Suwayomi/Suwayomi-Server")!)
                }
            }
            if let work = center.work {
                Divider()
                HStack {
                    ProgressView().controlSize(.small)
                    Text(work)
                    Spacer()
                    Button("Cancel") { center.cancel() }
                }.padding(12)
            } else if let status = center.status {
                Divider()
                Text(status).font(.callout).foregroundStyle(.secondary).padding(10)
            }
        }
        .onAppear { if center.runtime.installed && center.api == nil { center.start() } }
        .onChange(of: center.visibleSection) {
            filter = ""
            language = ""
        }
        .alert("Extensions", isPresented: Binding(get: { center.error != nil }, set: { _ in center.error = nil })) {
            Button("OK", role: .cancel) {}
        } message: { Text(center.error ?? "") }
        .alert(confirmation?.title ?? "", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { item in
            Button(item.button) { item.action() }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.message) }
    }

    private var repositories: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add an extension repository").font(.title3.bold())
            HStack {
                TextField("HTTPS repository URL or Mihon link", text: $center.storeAddress)
                    .textFieldStyle(.roundedBorder).onSubmit { addRepository() }
                Button("Add") { addRepository() }.buttonStyle(.borderedProminent).disabled(center.storeAddress.isEmpty)
            }
            Text("Use a trusted store index, repo.json or index.min.json link. Adding a repository lists its extensions. You choose which ones to install.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !center.stores.contains(where: { $0.indexUrl == ExtensionStore.keiyoushiIndex }) {
                HStack {
                    Button("Add Keiyoushi") {
                        installedOnly = false
                        center.changeStore(add: true, address: ExtensionStore.keiyoushiIndex)
                    }
                    Text("github.com/keiyoushi/extensions").foregroundStyle(.secondary)
                }
            }
            if !center.stores.isEmpty {
                Divider()
                Text("Repositories").font(.headline)
                storeList
            }
        }.padding(20)
    }

    private var storeList: some View {
        ScrollView {
            ForEach(center.stores) { store in
                HStack(spacing: 16) {
                    Button {
                        installedOnly = false
                        center.showExtensions(from: store)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox").font(.title2).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.name).font(.headline)
                                Text(store.indexUrl).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                if !store.signingKey.isEmpty {
                                    Text("Reported key · \(store.signingKey)").font(.caption.monospaced()).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Browse extensions from \(store.name)")
                    .contextMenu {
                        Button("Copy Repository URL") { copy(store.indexUrl) }
                        if !store.signingKey.isEmpty {
                            Button("Copy Reported Key") { copy(store.signingKey) }
                        }
                    }
                    Button("Remove") {
                        confirmation = Confirmation(title: "Remove \(store.name)?",
                            message: "Installed extensions and downloaded chapters will stay on this Mac.", button: "Remove") {
                            center.changeStore(add: false, address: store.indexUrl)
                        }
                    }
                }.padding(.vertical, 10)
                Divider()
            }
        }
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func addRepository() {
        guard !center.storeAddress.isEmpty else { return }
        installedOnly = false
        center.changeStore(add: true, address: center.storeAddress)
    }

    private func searchBar(_ languages: [String]) -> some View {
        HStack {
            TextField("Filter by name", text: $filter).textFieldStyle(.roundedBorder)
            Picker("Language", selection: $language) {
                Text("All languages").tag("")
                ForEach(Set(languages).sorted(), id: \.self) { code in
                    Text(code == "all" ? "Multilingual" : Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                }
            }.labelsHidden().frame(width: 146)
            if center.visibleSection == .extensions && center.packages.contains(where: \.isInstalled) {
                Toggle("Installed", isOn: $installedOnly)
            }
        }.padding(.horizontal, 16).padding(.top, 12)
    }

    private func packages(_ api: ExtensionAPI) -> some View {
        let catalog = center.catalog
        let matches = catalog.filter { item in
            (!installedOnly || item.isInstalled) && (language.isEmpty || item.lang == language)
                && (!safeOnly || item.isInstalled || item.contentWarning == "SAFE")
                && (filter.isEmpty || item.name.localizedCaseInsensitiveContains(filter) || item.id.localizedCaseInsensitiveContains(filter))
        }
        return VStack {
            if let store = center.selectedStore {
                HStack {
                    Label(store.name, systemImage: "shippingbox").font(.headline)
                    Spacer()
                    Button("All Extensions") {
                        center.showExtensions()
                        filter = ""
                        language = ""
                        installedOnly = false
                    }
                }.padding(.horizontal, 16).padding(.top, 12)
            }
            searchBar(catalog.map(\.lang))
            HStack {
                Text(matches.count == 1 ? "1 extension" : "\(matches.count) extensions").foregroundStyle(.secondary)
                Spacer()
                Toggle("Hide mature sources", isOn: $safeOnly).toggleStyle(.switch).controlSize(.small)
            }.padding(.horizontal, 18)
            if matches.isEmpty { noMatches }
            else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { item in
                            packageRow(item, api: api)
                            Divider()
                        }
                    }.padding(.horizontal, 18)
                }
            }
        }.onChange(of: center.packages.contains(where: \.isInstalled), initial: true) { _, hasInstalled in
            if !hasInstalled { installedOnly = false }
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
            } else { Button("Install") { confirm(item, .install) } }
        }.padding(.vertical, 9)
    }

    @ViewBuilder private func openButton(_ item: SourceExtension) -> some View {
        let registered = center.sources(for: item)
        let available = registered.filter { !safeOnly || $0.contentWarning == "SAFE" }
        if available.count == 1, let only = available.first {
            Button("Open") { center.browse(only) }
        } else if !available.isEmpty {
            Menu("Open") {
                ForEach(available) { option in
                    Button("\(option.name) · \(option.lang.uppercased())") { center.browse(option) }
                }
            }.fixedSize()
        } else {
            Text(registered.isEmpty ? "No sources" : "Hidden by filter").foregroundStyle(.secondary)
        }
    }

    private func sources(_ api: ExtensionAPI) -> some View {
        let pins = model.library.pinnedSources ?? []
        let matches = center.sources.filter { item in
            (language.isEmpty || language == item.lang) && (!safeOnly || item.contentWarning == "SAFE")
                && (filter.isEmpty || item.name.localizedCaseInsensitiveContains(filter))
        }
        .sorted { pins.contains($0.id) && !pins.contains($1.id) }
        return VStack {
            HStack {
                searchBar(center.sources.map(\.lang))
                Button("Search Manga…") { searching = true }.disabled(matches.isEmpty)
                    .padding(.trailing, 16).padding(.top, 12)
            }.sheet(isPresented: $searching) { SourceSearch(model: model, api: api, sources: matches) }
            if matches.isEmpty { noMatches }
            else {
                List(matches) { source in
                    HStack {
                        Button {
                            var updated = pins
                            if !updated.insert(source.id).inserted { updated.remove(source.id) }
                            model.library.pinnedSources = updated
                        } label: { Image(systemName: pins.contains(source.id) ? "pin.fill" : "pin") }
                        .buttonStyle(.plain).help("Pin source")
                        Button { Task { @MainActor in center.browse(source) } } label: {
                            HStack(spacing: 12) {
                                ExtensionIcon(package: source.package.pkgName, api: api)
                                Text(source.name).font(.headline)
                                Text(source.lang.uppercased()).foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }.listStyle(.inset)
            }
        }
    }

    private var noMatches: some View {
        ContentUnavailableView {
            Label("No matches", systemImage: "magnifyingglass")
        } actions: {
            if !filter.isEmpty || !language.isEmpty || (center.visibleSection == .extensions && installedOnly) {
                Button("Clear Filters") { filter = ""; language = ""; installedOnly = false }
            } else if center.visibleSection == .sources && safeOnly {
                Text("The current content filter hides these sources.").foregroundStyle(.secondary)
                Button("Browse Extensions") { center.showExtensions() }
            } else {
                Button("Manage Repositories") { center.section = .stores }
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
