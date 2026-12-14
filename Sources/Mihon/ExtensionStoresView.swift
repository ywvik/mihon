import SwiftUI

struct ExtensionStoresView: View {
    @Bindable var center: ExtensionCenter
    @State private var removing: ExtensionStore?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Button { center.showExtensions() } label: { Image(systemName: "arrow.left") }
                    .keyboardShortcut("[").help("Back to Extensions")
                Text("Extension stores").font(.title2)
                Spacer()
                Button { center.refreshStores() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh extension stores")
            }.buttonStyle(.plain).font(.title3).padding(20)

            ZStack(alignment: .bottomTrailing) {
                if center.stores.isEmpty {
                    ContentUnavailableView {
                        Label("You haven’t added an extension store yet", systemImage: "tag")
                    } actions: {
                        Button("Add Keiyoushi") {
                            center.storeAddress = ExtensionStore.keiyoushiIndex
                            center.addingStore = true
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(center.stores) { store in
                                storeCard(store)
                            }
                        }.padding(.horizontal, 18).padding(.bottom, 90)
                    }
                }
                Button {
                    center.storeAddress = ""
                    center.addingStore = true
                } label: {
                    Label("Add", systemImage: "plus").font(.headline).padding(.horizontal, 12).padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 16))
                .controlSize(.large).padding(18).help("Add extension store")
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .confirmationDialog("Remove extension store?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { store in
            Button("Remove \(store.name)", role: .destructive) {
                center.changeStore(add: false, address: store.indexUrl)
            }
            Button("Cancel", role: .cancel) {}
        } message: { store in
            Text("\(store.indexUrl)\nInstalled extensions and downloaded chapters will stay on this Mac.")
        }
        .sheet(isPresented: $center.addingStore) { AddExtensionStore(center: center) }
    }

    private func storeCard(_ store: ExtensionStore) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Button { center.showExtensions(from: store) } label: {
                HStack(spacing: 14) {
                    Image(systemName: "tag").font(.title3)
                    Text(store.name).font(.headline).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 41)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Browse \(store.name) extensions")
            HStack(spacing: 8) {
                if let website = store.website {
                    Link(destination: website) { Image(systemName: "globe").frame(width: 30, height: 30) }
                        .help("Open website").accessibilityLabel("Open website")
                }
                if let discord = store.discord {
                    Link(destination: discord) { Image(systemName: "bubble.left.and.bubble.right").frame(width: 30, height: 30) }
                        .help("Open Discord").accessibilityLabel("Open Discord")
                }
                Button { copy(store.indexUrl, status: "Store index URL copied") } label: {
                    Image(systemName: "doc.on.doc").frame(width: 30, height: 30)
                }.help("Copy store index URL").accessibilityLabel("Copy store index URL")
                Button { removing = store } label: {
                    Image(systemName: "trash").frame(width: 30, height: 30)
                }.help("Remove extension store").accessibilityLabel("Remove extension store")
            }.buttonStyle(.plain).font(.title3).padding(.trailing, 9).padding(.bottom, 7)
        }
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
        .contextMenu {
            Text(store.indexUrl)
            Button("Copy Store Index URL") { copy(store.indexUrl, status: "Store index URL copied") }
            if !store.signingKey.isEmpty {
                Text("Reported key · \(store.signingKey)")
                Button("Copy Reported Key") { copy(store.signingKey, status: "Reported key copied") }
            }
        }
    }

    private func copy(_ value: String, status: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        center.status = status
    }
}

struct AddExtensionStore: View {
    @Bindable var center: ExtensionCenter
    @FocusState private var focused: Bool

    var body: some View {
        let address = center.storeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = center.duplicateStore(address)
        let valid = (try? ExtensionStore.address(address)) != nil
        VStack(alignment: .leading, spacing: 15) {
            Text("Add extension store").font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                Text("Store index URL").font(.headline)
                TextField("HTTPS address or Mihon link", text: $center.storeAddress)
                    .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused).disabled(center.busy)
                if duplicate { Text("This extension store is already listed.").foregroundStyle(.red) }
                else if !valid && !address.isEmpty { Text("Enter a valid HTTPS store index URL.").foregroundStyle(.red) }
                else { Text("Use a store you trust. Adding it lists its extensions for review.").foregroundStyle(.secondary) }
                if let problem = center.error { Text(problem).foregroundStyle(.red).lineLimit(4) }
            }
            HStack {
                if !center.duplicateStore(ExtensionStore.keiyoushiIndex) {
                    Button("Use Keiyoushi") { center.storeAddress = ExtensionStore.keiyoushiIndex }.disabled(center.busy)
                }
                Spacer()
                Button("Cancel") {
                    if center.busy { center.cancel() }
                    center.error = nil
                    center.addingStore = false
                }.keyboardShortcut(.cancelAction)
                Button(center.busy ? "Adding…" : "Add") {
                    center.changeStore(add: true, address: address)
                }.keyboardShortcut(.defaultAction).disabled(!valid || duplicate || center.busy)
            }
        }
        .padding(24).frame(width: 500).interactiveDismissDisabled(center.busy)
        .onAppear { focused = true }
        .onChange(of: center.storeAddress) { center.error = nil }
    }
}
