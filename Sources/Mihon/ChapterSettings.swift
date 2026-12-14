import SwiftUI

struct ChapterSettings: View {
    @Bindable var model: LibraryModel
    let series: String
    let groups: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var tab = Tab.filter

    private enum Tab { case filter, sort, display }

    var body: some View {
        let options = Binding(
            get: { model.library.options(for: series) },
            set: { model.library.setOptions($0, for: series) }
        )
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Chapter Settings").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Picker("Settings", selection: $tab) {
                Text("Filter").tag(Tab.filter)
                Text("Sort").tag(Tab.sort)
                Text("Display").tag(Tab.display)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                switch tab {
                case .filter:
                    filter("Reading status", "Read", "Unread", options.read)
                    filter("Downloads", "Downloaded", "Not Downloaded", options.downloaded)
                    filter("Bookmarks", "Bookmarked", "Not Bookmarked", options.bookmarked)
                    let current = options.wrappedValue.group
                    if !groups.isEmpty || !current.isEmpty {
                        Picker(selection: options.group) {
                            Text("All").tag("")
                            ForEach(groups, id: \.self) { Text($0).tag($0) }
                            if !current.isEmpty && !groups.contains(current) {
                                Text("\(current) (unavailable)").tag(current)
                            }
                        } label: { Text("Translation group").frame(width: 126, alignment: .leading) }
                    }
                case .sort:
                    Picker("Sort by", selection: options.sort) {
                        Text("Source order").tag(ChapterOptions.Sort.source)
                        Text("Chapter number").tag(ChapterOptions.Sort.number)
                        Text("Upload date").tag(ChapterOptions.Sort.date)
                        Text("Title").tag(ChapterOptions.Sort.title)
                    }.pickerStyle(.radioGroup)
                    Picker("Order", selection: options.descending) {
                        Text("Ascending").tag(false)
                        Text("Descending").tag(true)
                    }.pickerStyle(.segmented)
                case .display:
                    Picker("Show", selection: options.numberOnly) {
                        Text("Chapter title").tag(false)
                        Text("Chapter number").tag(true)
                    }.pickerStyle(.segmented)
                    Toggle("Upload date", isOn: options.showDates)
                    Toggle("Translation group", isOn: options.showGroups)
                    Toggle("Downloaded chapter previews", isOn: options.showThumbnails)
                }
            }.frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading)
            Divider()
            HStack {
                Button("Reset to Default") {
                    model.library.chapterOptions?.removeValue(forKey: series)
                }.disabled(model.library.chapterOptions?[series] == nil)
                Spacer()
                Button("Use as Default") {
                    model.library.defaultChapterOptions = options.wrappedValue.shared
                }
                .disabled(options.wrappedValue.shared == (model.library.defaultChapterOptions ?? ChapterOptions()))
                .help("Use these settings for series without custom settings. Translation groups stay specific to this series.")
            }
        }.padding(18).frame(width: 414)
    }

    private func filter(_ label: String, _ yes: String, _ no: String,
                        _ value: Binding<ChapterOptions.Filter>) -> some View {
        Picker(selection: value) {
            Text("All").tag(ChapterOptions.Filter.all)
            Text(yes).tag(ChapterOptions.Filter.yes)
            Text(no).tag(ChapterOptions.Filter.no)
        } label: { Text(label).frame(width: 126, alignment: .leading) }
    }
}
