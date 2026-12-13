import SwiftUI

struct SourcePreference: Decodable {
    let type: String
    let props: Properties

    struct Properties: Decodable {
        let title: String?
        let summary: String?
        let enabled: Bool?
        let visible: Bool?
        let entries: [String]?
        let entryValues: [String]?
        let currentValue: Value?
        let defaultValue: Value?
        var value: String { currentValue?.text ?? defaultValue?.text ?? "" }
    }

    struct Value: Decodable {
        let text: String
        init(from decoder: Decoder) throws {
            let data = try decoder.singleValueContainer()
            if let string = try? data.decode(String.self) { text = string }
            else if let bool = try? data.decode(Bool.self) { text = String(bool) }
            else if let array = try? data.decode([String].self) {
                text = String(decoding: try JSONEncoder().encode(array), as: UTF8.self)
            } else { text = "" }
        }
    }
}

struct SourcePreferencesView: View {
    @Bindable var center: ExtensionCenter
    let source: MangaSource
    @State private var edits = [Int: String]()

    var body: some View {
        VStack(alignment: .leading) {
            Text(source.name + " Settings").font(.title2.bold())
            Form {
                ForEach(Array((center.preferences ?? []).enumerated()), id: \.offset) { index, option in
                    if option.props.visible != false {
                        Section {
                            editor(index, option)
                                .disabled(option.props.enabled == false)
                        } footer: {
                            if let summary = option.props.summary { Text(summary.replacingOccurrences(of: "%s", with: option.props.value)) }
                        }
                    }
                }
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { center.preferences = nil }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let api = center.api else { return }
                    center.preferences = nil
                    center.run("Saving preferences…") {
                        for (position, value) in edits {
                            try await api.changePreference(source, position: position, value: value)
                        }
                        center.results = try await api.manga(source: source, query: center.search,
                                                            latest: center.latest, page: 1).mangaList
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 490, height: 400)
    }

    @ViewBuilder private func editor(_ index: Int, _ option: SourcePreference) -> some View {
        let field = option.props
        let label = field.title ?? "Preference"
        let binding = Binding(get: { edits[index] ?? field.value }, set: { edits[index] = $0 })
        if option.type.contains("Switch") || option.type.contains("CheckBox") {
            Toggle(label, isOn: Binding(get: { binding.wrappedValue == "true" },
                                       set: { binding.wrappedValue = String($0) }))
        } else if let entries = field.entries, let values = field.entryValues, entries.count == values.count {
            if option.type.contains("MultiSelect") {
                Text(label)
                ForEach(entries.indices, id: \.self) { position in
                    let selected = (try? JSONDecoder().decode(Set<String>.self, from: Data(binding.wrappedValue.utf8))) ?? []
                    Toggle(entries[position], isOn: Binding(get: { selected.contains(values[position]) }, set: { enabled in
                        var next = selected
                        if enabled { next.insert(values[position]) } else { next.remove(values[position]) }
                        if let data = try? JSONEncoder().encode(next) { binding.wrappedValue = String(decoding: data, as: UTF8.self) }
                    }))
                }
            } else {
                Picker(label, selection: binding) {
                    ForEach(entries.indices, id: \.self) { Text(entries[$0]).tag(values[$0]) }
                }
            }
        } else if option.type.contains("EditText") {
            TextField(label, text: binding)
        } else { Text(label) }
    }
}
