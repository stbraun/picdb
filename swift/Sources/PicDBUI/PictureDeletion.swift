// The questions before pictures are deleted, shared by the Pictures tab and
// the picture lists of the Tags, Groups and Persons tabs: delete from the
// database, or also move the files to the Trash, which asks once more
// unless Settings turned that question off.

import PicDBCore
import SwiftUI

struct PictureDeletionDialogs: ViewModifier {
    @Binding var isPresented: Bool
    /// Pictures to delete, counted in the titles.
    let count: Int
    let delete: (_ moveFilesToTrash: Bool) -> Void
    @State private var confirmingTrash = false
    @AppStorage(AppSettings.confirmFileDeletionKey, store: AppSettings.defaults)
    private var confirmFileDeletion = true

    func body(content: Content) -> some View {
        content
            .confirmationDialog(deleteTitle, isPresented: $isPresented) {
                Button("Delete from Database", role: .destructive) { delete(false) }
                Button("Delete and Move Files to Trash", role: .destructive) {
                    if confirmFileDeletion {
                        // Present after this dialog has closed.
                        Task { @MainActor in confirmingTrash = true }
                    } else {
                        delete(true)
                    }
                }
            } message: {
                Text("Tag and group assignments are removed, too. Files stay on disk "
                     + "unless you move them to the Trash.")
            }
            .confirmationDialog(trashTitle, isPresented: $confirmingTrash) {
                Button("Move to Trash", role: .destructive) { delete(true) }
            } message: {
                Text("The pictures are deleted from the database and their files are moved "
                     + "to the Trash. You can turn this question off in Settings.")
            }
    }

    private var deleteTitle: String { "Delete \(count) picture\(count == 1 ? "" : "s")?" }

    private var trashTitle: String {
        "Move \(count) file\(count == 1 ? "" : "s") to the Trash?"
    }
}

extension View {
    func pictureDeletionDialogs(isPresented: Binding<Bool>, count: Int,
                                delete: @escaping (_ moveFilesToTrash: Bool) -> Void)
        -> some View {
        modifier(PictureDeletionDialogs(isPresented: isPresented, count: count, delete: delete))
    }
}
