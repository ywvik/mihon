import LocalAuthentication
import SwiftUI

@MainActor @Observable
final class LibraryLock {
    private let defaults: UserDefaults
    private let key = "requireLibraryAuthentication"
    private(set) var enabled: Bool
    private(set) var locked: Bool
    private(set) var authenticating = false
    var message: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let required = defaults.bool(forKey: key)
        enabled = required
        locked = required
    }

    func lock() {
        guard enabled else { return }
        locked = true
        message = nil
    }

    func setEnabled(_ value: Bool) {
        guard !locked, !authenticating else { return }
        if value {
            var problem: NSError?
            guard LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &problem) else {
                message = problem?.localizedDescription ?? "Set up a Mac login password to use this feature."
                return
            }
        }
        defaults.set(value, forKey: key)
        enabled = value
        message = nil
    }

    func unlock() async {
        guard locked, !authenticating else { return }
        authenticating = true
        defer { authenticating = false }
        do {
            let context = LAContext()
            let approved = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                             localizedReason: "Unlock your Mihon library.")
            if approved { locked = false; message = nil }
        } catch { message = error.localizedDescription }
    }
}

struct LockedLibrary: View {
    let privacy: LibraryLock

    var body: some View {
        ContentUnavailableView {
            Label("Mihon is locked", systemImage: "lock.fill")
        } description: {
            if let message = privacy.message { Text(message) }
        } actions: {
            Button("Unlock") { Task { await privacy.unlock() } }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(privacy.authenticating)
        }.navigationTitle("Mihon")
    }
}
