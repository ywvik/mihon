import SwiftUI

struct DisplayFilters: View {
    @Bindable var model: LibraryModel

    var body: some View {
        Toggle("Grayscale", isOn: Binding(get: { model.library.preferences.grayscale == true },
                                          set: { model.library.preferences.grayscale = $0 }))
        Toggle("Invert colors", isOn: Binding(get: { model.library.preferences.invert == true },
                                              set: { model.library.preferences.invert = $0 }))
        Picker("Page brightness", selection: Binding(get: { model.library.preferences.brightness ?? 0 },
                                                     set: { model.library.preferences.brightness = $0 })) {
            ForEach([-30, -15, 0, 15, 30], id: \.self) { level in
                Text(level == 0 ? "Normal" : "\(level)%").tag(Double(level) / 100)
            }
        }
        Toggle("Skip completed chapters", isOn: Binding(get: { model.library.preferences.skipCompleted == true },
                                                        set: { model.library.preferences.skipCompleted = $0 }))
    }
}

struct StatisticsView: View {
    @Bindable var model: LibraryModel
    @State private var clearing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chapters = model.library.chapters
        let completed = chapters.filter(\.completed)
        let seconds = chapters.reduce(0.0) { $0 + Double($1.readingSeconds ?? 0) }
        VStack {
            HStack {
                Text("Reading Statistics").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .horizontal])
            Form {
                Section("Library") {
                    LabeledContent("Followed series", value: model.library.following.count.formatted())
                    LabeledContent("Local chapters", value: chapters.count.formatted())
                    LabeledContent("Downloaded chapters", value: chapters.filter { $0.origin != nil }.count.formatted())
                    LabeledContent("Bookmarked pages", value: model.badge(for: .bookmarks).formatted())
                }
                Section("Reading") {
                    LabeledContent("Time in the reader", value: Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond)))
                    LabeledContent("Finished chapters", value: completed.count.formatted())
                    LabeledContent("In progress", value: chapters.filter(Shelf.current.contains).count.formatted())
                    if !chapters.isEmpty {
                        ProgressView(value: Double(completed.count), total: Double(chapters.count))
                    }
                    Button("Clear History…") { clearing = true }.disabled(!chapters.contains { $0.opened != nil })
                }
                Section {
                    Toggle("Incognito reading", isOn: $model.incognito)
                } footer: {
                    Text("Reading history, time and progress won’t change. Downloads, bookmarks and network activity can still leave a record. Incognito ends when you quit.")
                }
            }.formStyle(.grouped)
        }.frame(width: 440, height: 505)
        .confirmationDialog("Clear your reading history?", isPresented: $clearing) {
            Button("Clear History", role: .destructive) {
                for index in model.library.chapters.indices { model.library.chapters[index].opened = nil }
            }
        } message: { Text("This clears History and Continue Reading. Saved progress and bookmarks stay in place.") }
    }
}
