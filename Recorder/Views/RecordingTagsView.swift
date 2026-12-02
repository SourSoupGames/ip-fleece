import SwiftUI
import UIKit

enum LibraryTagPanel: Identifiable {
    case manage, filter, assign(Recording)

    var id: String {
        switch self {
        case .manage: return "manage"
        case .filter: return "filter"
        case .assign(let recording): return recording.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .manage: return "Manage Tags"
        case .filter: return "Filter by Tag"
        case .assign: return "Set Recording Tag"
        }
    }
}

/// The tag palette is shared by the Library menu and its play buttons.
extension RecordingTag {
    var tint: Color { Color(uiColor: UIColor(rgb: rgb)) }
}

struct RecordingTagsView: View {
    let panel: LibraryTagPanel
    @Environment(RecordingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var editingID = RecordingTags.defaultID
    @State private var draftName = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                switch panel {
                case .manage:
                    management
                case .filter:
                    filters
                case .assign(let recording):
                    assignments(recording)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fleeceBackground.ignoresSafeArea())
            .navigationTitle(panel.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert(store.tags.tag(editingID) == nil ? "New Tag" : "Rename Tag", isPresented: $isEditing) {
                TextField("Tag name", text: $draftName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { saveName() }
                    .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("Tags can be up to 32 characters.")
            }
            .alert("Couldn't Save Tag", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
        .tint(Color.fleeceInk)
    }

    private var management: some View {
        Section {
            ForEach(store.tags.active) { tag in
                Button {
                    beginEditing(tag.id)
                } label: {
                    HStack {
                        swatch(tag)
                        Spacer()
                        if tag.id == RecordingTags.defaultID {
                            Text("Default")
                                .font(.caption)
                                .foregroundStyle(Color.fleeceSecondaryInk)
                        }
                        Image(systemName: "pencil")
                            .imageScale(.small)
                            .foregroundStyle(Color.fleeceSecondaryInk)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityHint("Renames this tag")
            }
            addTagButton
        } footer: {
            Text("Each recording has one tag. New and existing untagged recordings use the default. \(store.tags.active.count) of \(RecordingTags.palette.count) tags in use.")
        }
    }

    @ViewBuilder
    private var filters: some View {
        Section {
            ForEach(store.tags.active) { tag in
                Toggle(isOn: Binding(get: { store.tags.isShown(tag.id) }, set: { store.setTagShown(tag.id, $0) })) {
                    swatch(tag)
                }
                .tint(Color(uiColor: Palette.deepMoss))
            }
        } footer: {
            Text("Turn off a tag to hide those recordings from the library.")
        }
        Section {
            Button("Show All Tags") { store.showAllTags() }
                .disabled(!store.tags.hasFilter)
        }
    }

    private func assignments(_ recording: Recording) -> some View {
        Section {
            ForEach(store.tags.active) { tag in
                let selected = store.tag(for: recording).id == tag.id
                Button {
                    store.assignTag(tag.id, to: recording)
                    dismiss()
                } label: {
                    HStack {
                        swatch(tag)
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            addTagButton
        } header: {
            Text(recording.displayTitle())
        } footer: {
            Text("The tag also sets the recording's play button colour.")
        }
    }

    @ViewBuilder
    private var addTagButton: some View {
        if let id = store.tags.nextFreeID {
            Button {
                beginEditing(id)
            } label: {
                Label("New Tag", systemImage: "plus.circle")
            }
        }
    }

    private func swatch(_ tag: RecordingTag) -> some View {
        Label {
            Text(tag.name)
                .foregroundStyle(Color.fleeceInk)
        } icon: {
            Circle()
                .fill(tag.tint)
                .frame(width: 15, height: 15)
                .accessibilityHidden(true)
        }
    }

    private func beginEditing(_ id: Int) {
        editingID = id
        draftName = store.tags.tag(id)?.name ?? ""
        isEditing = true
    }

    private func saveName() {
        do {
            try store.nameTag(editingID, draftName)
            if case .assign(let recording) = panel {
                store.assignTag(editingID, to: recording)
                dismiss()
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
