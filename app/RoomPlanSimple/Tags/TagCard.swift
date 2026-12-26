/*
Scan-to-Plan addition.

Two screens about who did what:
  - TagCard: tap a pin. Its name, who made it, everyone's notes one under the other (like comments in Google Docs), and the area to avoid.
  - ActivityList: everything people did in this room, newest first.
A color is never the only sign: a name always stands next to it, for people who can't tell the colors apart.
*/

import SwiftUI

@MainActor
final class TagCardModel: ObservableObject {
    @Published var tag: Tag                 // the Workspace puts the others' changes in here while the card is open
    @Published var colors: [String: Int]
    let isNew: Bool
    let isClosed: Bool                      // a finished plan: look, don't touch
    let change: (@escaping (inout Tag) -> Void) -> Void
    let delete: () -> Void
    var close: () -> Void = {}
    var showPhoto: (() -> Void)?            // nil = not tied to a scanned object

    init(_ tag: Tag, colors: [String: Int], isNew: Bool, isClosed: Bool, change: @escaping (@escaping (inout Tag) -> Void) -> Void, delete: @escaping () -> Void) {
        self.tag = tag
        self.colors = colors
        self.isNew = isNew
        self.isClosed = isClosed
        self.change = change
        self.delete = delete
    }
}

/// A round badge with someone's first letter, in their color
struct PersonBadge: View {
    let name: String
    let colors: [String: Int]
    var body: some View {
        Text(name == "me" ? "·" : name.prefix(1).uppercased())
            .font(.subheadline.bold())
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Circle().fill(Color(TeamColor.of(name, colors) ?? .systemGray)))
            .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
            .accessibilityHidden(true)      // the name is right next to it
    }
}

struct TagCard: View {
    @ObservedObject var model: TagCardModel
    @State private var name: String
    @State private var draft = ""
    @FocusState private var isNaming: Bool

    init(_ model: TagCardModel) {
        self.model = model
        _name = State(initialValue: model.isNew ? "" : model.tag.label)
    }

    private var tag: Tag { model.tag }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if model.isClosed { Text(tag.label).font(.headline) } else {
                        // A pasted page would push everything else off the screen
                        TextField("Name (e.g. Drum, Door 2)", text: $name)
                            .font(.headline)
                            .focused($isNaming)
                            .submitLabel(.done)
                            .onSubmit(saveName)
                            .onChange(of: name) { if name.count > Tag.longestLabel { name = String(name.prefix(Tag.longestLabel)) } }
                    }
                    person(tag.source == "human" ? tag.author : nil, made, tag.source == "human" ? nil : tag.updatedAt)
                    if let who = tag.changedBy, tag.source != "human" || who != tag.author {
                        person(who, tag.source == "human" ? "changed it last" : tag.status == "edited" ? "gave it this name" : "confirmed the name", tag.updatedAt)
                    }
                }
                if tag.isPending || model.showPhoto != nil {
                    Section {
                        if tag.isPending, !model.isClosed {
                            Button { model.change { $0 = AutoLabel.confirm($0) } } label: { Label("Yes, it's a \(tag.label)", systemImage: "checkmark.circle.fill") }
                        }
                        if let photo = model.showPhoto { Button(action: photo) { Label("See the scan photo", systemImage: "photo") } }
                    } header: { if tag.isPending { Text("Nobody confirmed this name yet") } }
                }
                Section("Notes") {
                    if tag.shownNotes.isEmpty { Text(model.isClosed ? "No notes." : "No notes yet.").foregroundStyle(.secondary) }
                    ForEach(tag.shownNotes) { note in
                        HStack(alignment: .top, spacing: 10) {
                            PersonBadge(name: author(of: note), colors: model.colors)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(shown(author(of: note))).font(.subheadline.bold())
                                    Text(Self.ago(note.at)).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(note.text)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .deleteDisabled(model.isClosed || note.author != TagStore.author)       // you can only take back your own
                    }
                    .onDelete { rows in
                        let ids = rows.map { tag.shownNotes[$0].id }
                        model.change { t in for i in t.notes.indices where ids.contains(t.notes[i].id) { t.notes[i].text = "" } }
                    }
                    if !model.isClosed {
                        HStack {
                            TextField("Write a note", text: $draft, axis: .vertical).lineLimit(1...6)
                                .onChange(of: draft) { if draft.count > Tag.longestNote { draft = String(draft.prefix(Tag.longestNote)) } }
                            Button(action: saveNote) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .accessibilityLabel("Add note")
                        }
                    }
                }
                Section {
                    if model.isClosed { Text(tag.blocksRoute ? "The route avoids this area." : "The route may pass here.") } else {
                        Picker("Route avoids this", selection: Binding(get: { tag.blocksRoute ? tag.avoidSize : 0 }, set: setAvoid)) {
                            Text("No").tag(Float(0))
                            Text("Small, 0.8 m").tag(Float(0.8))
                            Text("Medium, 1.6 m").tag(Float(1.6))
                            Text("Large, 3 m").tag(Float(3))
                            if tag.blocksRoute, ![0.8, 1.6, 3].contains(tag.avoidSize) { Text(String(format: "%.1f m", tag.avoidSize)).tag(tag.avoidSize) }
                        }
                    }
                } footer: {
                    if tag.avoidSetBy == "app" { Text("Marked red by the app because of its name. If you change that, your choice stays.") }
                }
                if !model.isClosed, !model.isNew {
                    Button(tag.isPending ? "No, remove this tag" : "Delete tag", role: .destructive) { model.delete(); model.close() }
                }
            }
            .navigationTitle(model.isNew ? "New tag" : "Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.isNew { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.delete(); model.close() } } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { saveName(); saveNote(); model.close() } }
            }
            .onAppear { isNaming = model.isNew }
            .onChange(of: tag.label) { _, label in if !isNaming { name = label } }        // someone else renamed it
        }
    }

    private var made: String { tag.source == "human" ? "added this" : "The app suggested this name" }

    private func person(_ who: String?, _ what: String, _ at: String?) -> some View {
        HStack(spacing: 10) {
            if let who { PersonBadge(name: who, colors: model.colors) } else { Image(systemName: "sparkles").frame(width: 30, height: 30) }
            (Text(who.map { shown($0) + " " } ?? "").bold() + Text(what))
            Spacer()
            if let at { Text(Self.ago(at)).font(.caption).foregroundStyle(.secondary) }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func author(of note: TagNote) -> String { tag.source != "human" && note.author == tag.author ? "App" : note.author }
    private func shown(_ who: String) -> String { who == "me" ? "You" : who == TagStore.author ? "\(who) (you)" : who }

    private func saveName() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isClosed, !typed.isEmpty, typed != tag.label else { return }
        model.change { if $0.isPending { $0 = AutoLabel.confirm($0, newLabel: typed) } else { $0.label = typed } }
    }

    private func saveNote() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isClosed, !text.isEmpty else { return }
        draft = ""
        model.change { $0.notes.append(TagNote(author: TagStore.author, text: text, at: ISO8601DateFormatter().string(from: Date()))) }
    }

    private func setAvoid(_ size: Float) {
        model.change { t in
            t.blocksRoute = size > 0
            if size > 0 { t.avoidSize = size }
            t.avoidSetBy = "person"                 // the app leaves it alone from now on
        }
    }

    static func ago(_ iso: String) -> String { ISO8601DateFormatter().date(from: iso).map(ago) ?? "" }
    static func ago(_ date: Date) -> String {
        Date().timeIntervalSince(date) < 60 ? "just now" : RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
    }
}

struct ActivityList: View {
    let team: Team
    let close: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if !team.colors.isEmpty {
                    Section("People") {
                        ForEach(team.colors.keys.sorted(), id: \.self) { name in
                            HStack(spacing: 10) { PersonBadge(name: name, colors: team.colors); Text(name == TagStore.author ? "\(name) (you)" : name) }
                        }
                    }
                }
                Section("What they did") {
                    if team.activity.isEmpty { Text("Nothing yet. What people do while the room is live shows up here.").foregroundStyle(.secondary) }
                    ForEach(Array(team.activity.enumerated().reversed()), id: \.offset) { _, entry in
                        HStack(alignment: .top, spacing: 10) {
                            PersonBadge(name: entry.who, colors: team.colors)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.who).bold() + Text(" \(entry.what)")
                                Text(TagCard.ago(entry.at)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .font(.subheadline)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle("Who did what")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) } }
        }
    }
}
