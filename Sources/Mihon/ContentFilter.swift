import SwiftUI

struct ContentFilter: OptionSet {
    let rawValue: Int
    static let safe = ContentFilter(rawValue: 1)
    static let mixed = ContentFilter(rawValue: 2)
    static let adult = ContentFilter(rawValue: 4)
    static let filterInstalled = ContentFilter(rawValue: 8)
    static let key = "sourceContentFilter"

    static var initial: ContentFilter {
        let old = UserDefaults.standard.object(forKey: "hideMatureExtensions") as? Bool
        return old == false ? [.safe, .mixed, .adult, .filterInstalled] : [.safe, .filterInstalled]
    }

    func allows(_ warning: String, installed: Bool = false) -> Bool {
        if installed && !contains(.filterInstalled) { return true }
        switch warning {
        case "SAFE": return contains(.safe)
        case "MIXED": return contains(.mixed)
        case "NSFW": return contains(.adult)
        default: return false
        }
    }
}

struct ContentFilterPicker: View {
    @Binding var filter: ContentFilter

    private func choice(_ title: String, _ flag: ContentFilter) -> some View {
        Toggle(title, isOn: Binding(get: { filter.contains(flag) }, set: { selected in
            if selected { filter.insert(flag) } else { filter.remove(flag) }
        }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Allowed content warnings").font(.headline)
            HStack(spacing: 16) {
                choice("Safe", .safe)
                choice("Mixed", .mixed)
                choice("18+", .adult)
            }.toggleStyle(.checkbox)
            choice("Also apply to installed sources", .filterInstalled).toggleStyle(.checkbox)
            Text("These labels come from extensions. Installed packages stay listed so you can update or remove them.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
