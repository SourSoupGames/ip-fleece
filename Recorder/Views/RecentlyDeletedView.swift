import SwiftUI

/// Recordings deleted from the library. Nothing here is removed automatically: the user selects items,
/// then restores them or deletes them permanently after a confirmation.
struct RecentlyDeletedView: View {
    @Environment(RecordingStore.self) private var store
    @State private var selection = Set<DeletedRecording.ID>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmingDelete = false
    @State private var message: String?
    @State private var isWorking = false

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(store.deleted) { item in
                    DeletedRow(item: item)
                        .tag(item.id)
                }
            } footer: {
                Text("Recordings stay here until you delete them. They aren't shown in the Files app. Select recordings to restore them or delete them permanently.")
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .navigationTitle("Recently Deleted")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if store.deleted.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: "trash",
                                       description: Text("Recordings you delete from the library appear here."))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "Done" : "Select") {
                    if editMode.isEditing {
                        editMode = .inactive
                        selection.removeAll()
                    } else {
                        editMode = .active
                    }
                }
                .disabled(store.deleted.isEmpty && !editMode.isEditing)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editMode.isEditing {
                actionBar
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(confirmButtonTitle, role: .destructive) {
                run { await store.deletePermanently(selection) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
        .alert("Recorder", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .refreshable {
            await store.refreshDeleted()
        }
        .task {
            await store.refreshDeleted()
        }
    }

    private var actionBar: some View {
        HStack {
            Button("Restore") {
                run { await store.restore(selection) }
            }
            Spacer()
            Text(selection.isEmpty ? "Select recordings" : "\(selection.count) selected")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Delete", role: .destructive) {
                confirmingDelete = true
            }
            .tint(.red)
        }
        .disabled(selection.isEmpty || isWorking)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var confirmTitle: String {
        selection.count == 1 ? "Permanently delete this recording?" : "Permanently delete \(selection.count) recordings?"
    }

    private var confirmButtonTitle: String {
        selection.count == 1 ? "Delete Recording" : "Delete \(selection.count) Recordings"
    }

    /// Runs a restore or delete, then clears the selection of anything that's gone.
    private func run(_ action: @escaping () async -> String?) {
        isWorking = true
        Task {
            let failure = await action()
            let remaining = Set(store.deleted.map(\.id))
            selection.formIntersection(remaining)
            if store.deleted.isEmpty {
                editMode = .inactive
            }
            isWorking = false
            message = failure
        }
    }
}

private struct DeletedRow: View {
    let item: DeletedRecording

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.displayTitle())
                .font(.body.weight(.semibold))
                .lineLimit(2)
            HStack(spacing: 6) {
                if let deleted = item.deletedDate {
                    Text("Deleted \(DisplayDateFormatter.current.dateAndTime(deleted))")
                    Text("·")
                }
                Text(ByteCountFormatter.string(fromByteCount: item.file.size, countStyle: .file))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
