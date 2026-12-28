import SwiftUI

struct BatchEditView: View {
    let batch: BatchEdit
    let finish: (MarkdownEdit?) -> Void
    @State private var chosen: IndexSet
    @State private var value = ""
    @State private var suffix = ""
    @FocusState private var editing: Bool

    init(batch: BatchEdit, finish: @escaping (MarkdownEdit?) -> Void) {
        self.batch = batch
        self.finish = finish
        _chosen = State(initialValue: batch.lines ? IndexSet(integersIn: batch.hits.indices) : IndexSet(integer: batch.startIndex))
    }

    private var original: String { batch.source.substring(with: batch.hits[batch.startIndex].range) }

    private var canApply: Bool {
        guard !chosen.isEmpty else { return false }
        if batch.lines { return !value.isEmpty || !suffix.isEmpty }
        return !value.isEmpty && !value.utf16.elementsEqual(original.utf16)
    }

    private func apply() {
        if canApply { finish(batch.edit(chosen: chosen, value: value, suffix: suffix)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if batch.lines {
                Text(String(localized: "batch.lines", defaultValue: "Add prefix or suffix…").trimmingCharacters(in: CharacterSet(charactersIn: "…"))).font(.headline)
                HStack {
                    TextField(String(localized: "batch.prefix", defaultValue: "Prefix"), text: $value).focused($editing)
                    TextField(String(localized: "batch.suffix", defaultValue: "Suffix"), text: $suffix)
                }
            } else {
                HStack {
                    Text(String(localized: "batch.matches", defaultValue: "Edit matches…").trimmingCharacters(in: CharacterSet(charactersIn: "…"))).font(.headline)
                    Text(verbatim: original).font(.body.monospaced()).lineLimit(1).foregroundStyle(.secondary)
                }
                TextField(String(localized: "batch.replacement", defaultValue: "Replace with"), text: $value).focused($editing)
            }
            ScrollViewReader { reader in
                HStack {
                    Text(verbatim: "\(chosen.count) / \(batch.hits.count)").monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Button(String(localized: "batch.next", defaultValue: "Include next")) {
                        if let index = batch.index(after: chosen) {
                            chosen.insert(index)
                            reader.scrollTo(index, anchor: .center)
                        }
                    }.disabled(chosen.count == batch.hits.count)
                    Button(String(localized: "batch.all", defaultValue: "Include all")) {
                        chosen = IndexSet(integersIn: batch.hits.indices)
                    }.disabled(chosen.count == batch.hits.count)
                }
                List(batch.hits.indices, id: \.self) { i in
                    let hit = batch.hits[i]
                    Toggle(isOn: Binding(get: { chosen.contains(i) }, set: { on in
                        if on { chosen.insert(i) } else { chosen.remove(i) }
                    })) {
                        HStack(spacing: 10) {
                            Text(verbatim: "\(hit.line)").foregroundStyle(.secondary).frame(minWidth: 24, alignment: .trailing)
                            preview(hit, included: chosen.contains(i))
                                .lineLimit(1)
                        }.font(.callout.monospaced())
                    }
                    .toggleStyle(.checkbox)
                    .id(i)
                }
                .listStyle(.bordered)
                .onAppear { reader.scrollTo(batch.startIndex, anchor: .center) }
            }
            HStack {
                Spacer()
                Button(String(localized: "alert.save_changes.cancel", defaultValue: "Cancel")) { finish(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(String(localized: "batch.apply", defaultValue: "Apply"), action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canApply)
            }
        }
        .textFieldStyle(.roundedBorder)
        .onSubmit(apply)
        .padding(20)
        .frame(width: 520, height: 390)
        .onAppear { editing = true }
    }

    @ViewBuilder private func preview(_ hit: BatchEdit.Hit, included: Bool) -> some View {
        let start = hit.context.location, end = NSMaxRange(hit.range)
        let before = batch.source.substring(with: NSRange(location: start, length: hit.range.location - start))
        let after = batch.source.substring(with: NSRange(location: end, length: NSMaxRange(hit.context) - end))
        let match = Text(verbatim: batch.source.substring(with: hit.range))
        HStack(spacing: 0) {
            if batch.lines {
                if included { Text(verbatim: value).bold().foregroundStyle(Color.accentColor).layoutPriority(1) }
                match.truncationMode(.middle)
                if included { Text(verbatim: suffix).bold().foregroundStyle(Color.accentColor).layoutPriority(1) }
            } else {
                Text(verbatim: before).truncationMode(.head)
                if included && !value.isEmpty {
                    match.strikethrough().foregroundStyle(.secondary).layoutPriority(1)
                    Text(verbatim: " → ").foregroundStyle(.secondary).fixedSize()
                    Text(verbatim: value).bold().foregroundStyle(Color.accentColor).layoutPriority(2)
                } else {
                    match.bold().layoutPriority(1)
                }
                Text(verbatim: after)
            }
        }
    }
}
