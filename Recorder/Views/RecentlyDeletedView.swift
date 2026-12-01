import SwiftUI

/// Recordings deleted from the library. Nothing here is removed automatically: the user selects items,
/// then restores them or deletes them permanently after a confirmation.
struct RecentlyDeletedView: View {
    @Environment(RecordingStore.self) private var store
    @State private var selection = Set<DeletedRecording.ID>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmingDelete = false
    @State private var confirmingEmpty = false
    @State private var message: String?
    @State private var isWorking = false

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(store.deleted) { item in
                    DeletedRow(item: item)
                        .tag(item.id)
                }
            } header: {
                if !store.deleted.isEmpty {
                    Text(summary)
                        .textCase(nil)
                }
            } footer: {
                Text("Recordings stay here until you delete them. They aren't shown in the Files app. Select recordings to restore them or delete them permanently.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.fleeceBackground)
        .environment(\.editMode, $editMode)
        // The Library hides its bar for its own header; this screen keeps the standard one.
        .toolbar(.visible, for: .navigationBar)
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
            } else if !store.deleted.isEmpty {
                emptyBar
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
        .confirmationDialog(emptyTitle, isPresented: $confirmingEmpty, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) {
                // Only what was listed when the user confirmed, never anything that appears afterwards.
                let all = Set(store.deleted.map(\.id))
                run { await store.deletePermanently(all) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This frees \(totalSizeText) and can't be undone.")
        }
        .alert("Fleece", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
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

    private var emptyBar: some View {
        HStack {
            Text(summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Empty", role: .destructive) {
                confirmingEmpty = true
            }
            .tint(.red)
            .disabled(isWorking)
            .accessibilityLabel("Empty Recently Deleted")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var totalSizeText: String {
        ByteCountFormatter.string(fromByteCount: store.deleted.reduce(0) { $0 + $1.file.size }, countStyle: .file)
    }

    private var summary: String {
        let count = store.deleted.count
        return "\(count) recording\(count == 1 ? "" : "s") · \(totalSizeText)"
    }

    private var emptyTitle: String {
        let count = store.deleted.count
        return count == 1 ? "Permanently delete 1 recording?" : "Permanently delete all \(count) recordings?"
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
