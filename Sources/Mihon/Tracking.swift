import SwiftUI

struct Tracker: Decodable, Identifiable {
    struct Status: Decodable { let name: String; let value: Int }
    let id: Int
    let name: String
    let authUrl: String?
    let isLoggedIn: Bool
    let isTokenExpired: Bool
    let statuses: [Status]
    let scores: [String]

    var authorization: URL? {
        guard let authUrl, let url = URL(string: authUrl), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
}

struct TrackRecord: Decodable, Identifiable {
    let id: Int
    let trackerId: Int
    let title: String
    let lastChapterRead: Double
    let totalChapters: Int
    let status: Int
    let displayScore: String
}

struct TrackMatch: Decodable, Identifiable {
    let remoteId: String
    let title: String
    let totalChapters: Int
    let publishingStatus: String?
    var id: String { remoteId }
}

extension ExtensionAPI {
    func tracking(_ manga: OnlineManga) async throws -> ([Tracker], [TrackRecord]) {
        struct Result: Decodable {
            struct Payload: Decodable {
                struct Series: Decodable {
                    let sourceId: String
                    let url: String
                    let trackRecords: ExtensionInventory.Nodes<TrackRecord>
                }
                let trackers: ExtensionInventory.Nodes<Tracker>
                let manga: Series
            }
            let data: Payload
        }
        let data = try await graph("""
            { trackers { nodes { id name authUrl isLoggedIn isTokenExpired scores statuses { name value } } }
              manga(id: \(manga.id)) { sourceId url trackRecords { nodes {
                id trackerId title lastChapterRead totalChapters status displayScore
              } } } }
            """)
        let payload = try JSONDecoder().decode(Result.self, from: data).data
        guard payload.manga.sourceId == manga.sourceId, payload.manga.url == manga.url else {
            throw ReadingError("Refresh this series before connecting a tracker.")
        }
        return (payload.trackers.nodes, payload.manga.trackRecords.nodes)
    }

    func searchTracker(_ tracker: Tracker, title: String) async throws -> [TrackMatch] {
        struct Result: Decodable {
            struct Payload: Decodable {
                struct Matches: Decodable { let trackSearches: [TrackMatch] }
                let searchTracker: Matches
            }
            let data: Payload
        }
        let data = try await graph("""
            query($title:String!){ searchTracker(input:{trackerId:\(tracker.id),query:$title}) {
                trackSearches { remoteId title totalChapters publishingStatus }
            } }
            """, variables: ["title": title])
        return try JSONDecoder().decode(Result.self, from: data).data.searchTracker.trackSearches
    }

    func signIn(_ tracker: Tracker, username: String, secret: String) async throws {
        struct Response: Decodable {
            struct Login: Decodable { let isLoggedIn: Bool }
            let data: [String: Login]
        }
        let failure = ReadingError("Sign-in failed. Check your account details or start sign-in again.")
        do {
            let data: Data
            if tracker.authorization != nil {
                data = try await graph("""
                    mutation($url:String!){ loginTrackerOAuth(input:{trackerId:\(tracker.id),callbackUrl:$url}) { isLoggedIn } }
                    """, variables: ["url": secret])
            } else {
                data = try await graph("""
                    mutation($user:String!,$password:String!){
                        loginTrackerCredentials(input:{trackerId:\(tracker.id),username:$user,password:$password}) { isLoggedIn }
                    }
                    """, variables: ["user": username, "password": secret])
            }
            let response = try JSONDecoder().decode(Response.self, from: data)
            guard response.data.values.first?.isLoggedIn == true else { throw failure }
        } catch { throw failure }
    }

    func linkTracker(_ id: Int, manga: Int, match: TrackMatch) async throws {
        _ = try await graph("""
            mutation($id:LongString!){ bindTrack(input:{mangaId:\(manga),trackerId:\(id),remoteId:$id}) { clientMutationId } }
            """, variables: ["id": match.remoteId])
    }

    func updateTracker(_ record: TrackRecord, chapter: Double, status: Int, score: String) async throws {
        guard chapter.isFinite, chapter >= 0, record.totalChapters <= 0 || chapter <= Double(record.totalChapters) else {
            throw ReadingError("Enter a chapter within the series.")
        }
        _ = try await graph("""
            mutation($score:String!){ updateTrack(input:{recordId:\(record.id),lastChapterRead:\(chapter),
                status:\(status),scoreString:$score}) { clientMutationId } }
            """, variables: ["score": score])
    }
}

struct TrackingView: View {
    let api: ExtensionAPI
    let manga: OnlineManga
    @Environment(\.dismiss) private var dismiss
    @State private var trackers = [Tracker]()
    @State private var records = [TrackRecord]()
    @State private var selection: Int?
    @State private var username = ""
    @State private var secret = ""
    @State private var search = ""
    @State private var results: [TrackMatch]?
    @State private var match: TrackMatch?
    @State private var busy = false
    @State private var failure: String?

    var body: some View {
        VStack {
            HStack {
                Text("Tracking").font(.title2.bold())
                Text(manga.title).lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .horizontal])
            if let failure { Text(failure).foregroundStyle(.orange).padding(.horizontal) }
            if let service = trackers.first(where: { $0.id == selection }) {
                Form {
                    Picker("Service", selection: $selection) {
                        ForEach(trackers) { tracker in Text(tracker.name).tag(Optional(tracker.id)) }
                    }.onChange(of: selection) { clear() }
                    if service.isLoggedIn && !service.isTokenExpired {
                        if let record = records.first(where: { $0.trackerId == service.id }) {
                            RecordEditor(tracker: service, record: record) { chapter, status, score in
                                perform { try await api.updateTracker(record, chapter: chapter, status: status, score: score) }
                            }.id(record.id)
                            Button("Unlink from Mihon") {
                                perform {
                                    _ = try await api.graph("mutation { unbindTrack(input:{recordId:\(record.id),deleteRemoteTrack:false}) { clientMutationId } }")
                                }
                            }
                        } else { lookup(service) }
                        Button("Sign Out of \(service.name)") {
                            perform { _ = try await api.graph("mutation { logoutTracker(input:{trackerId:\(service.id)}) { isLoggedIn } }") }
                        }
                    } else { login(service) }
                }.formStyle(.grouped)
                .confirmationDialog("Link to \(service.name)?", isPresented: Binding(get: { match != nil },
                    set: { if !$0 { match = nil } }), presenting: match) { candidate in
                    Button("Link \(candidate.title)") {
                        perform { try await api.linkTracker(service.id, manga: manga.id, match: candidate) }
                    }
                } message: { _ in Text("This can add the title to your tracking account.") }
            } else if !busy {
                ContentUnavailableView {
                    Label("Tracking unavailable", systemImage: "list.bullet")
                } actions: { Button("Retry") { perform {} } }
            } else { Spacer() }
        }
        .disabled(busy).frame(width: 500, height: 410)
        .onAppear { search = manga.title; perform {} }
    }

    private func clear() {
        username = ""
        secret = ""
        failure = nil
        results = nil
    }

    private func login(_ service: Tracker) -> some View {
        Section {
            if let address = service.authorization {
                Link("Sign In to \(service.name) in Browser", destination: address)
                Text("After approving, copy the entire redirect address from the browser and paste it here.")
                SecureField("Redirect address", text: $secret)
            } else {
                TextField("Username or email", text: $username)
                SecureField("Password", text: $secret)
            }
            Button("Connect") {
                let credential = secret
                secret = ""
                perform { try await api.signIn(service, username: username, secret: credential) }
            }.disabled(secret.isEmpty || (service.authorization == nil && username.isEmpty))
        } footer: {
            Text("The local Suwayomi helper manages your session. Sign-in details are excluded from Mihon library backups.")
        }
    }

    @ViewBuilder private func lookup(_ service: Tracker) -> some View {
        HStack {
            TextField("Title", text: $search)
            Button("Search") {
                perform(refresh: false) { results = try await api.searchTracker(service, title: search) }
            }.disabled(search.isEmpty)
        }
        if let results {
            if results.isEmpty { Text("No matching titles. Try a different name.") }
            ForEach(results) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.title)
                        Text(item.publishingStatus ?? "").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Link…") { match = item }
                }
            }
        }
    }

    private func perform(refresh: Bool = true, _ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        failure = nil
        Task {
            defer { busy = false }
            do {
                try await action()
                if refresh {
                    (trackers, records) = try await api.tracking(manga)
                    if selection == nil { selection = trackers.first?.id }
                    clear()
                }
            } catch { failure = error.localizedDescription }
        }
    }
}

private struct RecordEditor: View {
    let tracker: Tracker
    let record: TrackRecord
    let update: (Double, Int, String) -> Void
    @State private var chapter = 0.0
    @State private var status = 0
    @State private var score = ""

    var body: some View {
        Section(record.title) {
            TextField("Last chapter read", value: $chapter, format: .number)
            Picker("Status", selection: $status) {
                ForEach(tracker.statuses, id: \.value) { Text($0.name).tag($0.value) }
            }
            Picker("Score", selection: $score) {
                ForEach(tracker.scores, id: \.self) { Text($0).tag($0) }
            }
            Button("Update \(tracker.name)") { update(chapter, status, score) }
        }.onAppear {
            chapter = record.lastChapterRead
            status = record.status
            score = record.displayScore
        }
    }
}
