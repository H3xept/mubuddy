import AppIntents
import Foundation
import NotesKit

/// Available as “Save a local note” in Shortcuts; accepts text from other apps and stores it on this iPhone.
struct SaveLocalNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Save a local note"
    static let description = IntentDescription("Save text in your local notes library.")

    @Parameter(title: "Title", default: "") var noteTitle: String
    @Parameter(title: "Text") var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let repository = NoteRepository(root: NotesModel.directory)
        let note = LocalNote(title: noteTitle, body: text)
        try await repository.save(note)
        NotificationCenter.default.post(name: .localNoteCreated, object: nil)
        return .result(dialog: "Saved to your local notes.")
    }
}

extension Notification.Name {
    static let localNoteCreated = Notification.Name("HIDPhone.localNoteCreated")
}
