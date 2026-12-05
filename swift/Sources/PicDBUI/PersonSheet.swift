// Find Person: mark a face in a picture, name the person, and look for the
// person in all pictures. Works on this Mac only, see FaceRecognition.

import Observation
import PicDBCore
import SwiftUI

@MainActor @Observable
final class PersonIdentification {
    let picture: PictureRecord
    private(set) var image: CGImage?
    private(set) var faces: [FaceRecord] = []
    private(set) var persons: [Person] = []
    private(set) var isBusy = true
    var errorMessage: String?
    /// The marked face.
    private(set) var markedID: Int?
    var name = ""
    /// How similar the marked face is to the person suggested for it.
    private(set) var suggestion: (person: Person, similarity: Float)?
    private var identified: [FaceRecord] = []
    private var rejections: [Int: Set<Int>] = [:]
    private let repository: Repository
    private let detector: Repository.FaceDetector?

    init(picture: PictureRecord, repository: Repository,
         detector: Repository.FaceDetector? = nil) {
        self.picture = picture
        self.repository = repository
        self.detector = detector
    }

    var marked: FaceRecord? { faces.first { $0.id == markedID } }

    func personName(of face: FaceRecord) -> String? {
        persons.first { $0.id == face.personID }?.identifier
    }

    var canSave: Bool {
        !isBusy && marked != nil && !trimmedName.isEmpty
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The known person with the entered name or alias.
    var enteredPerson: Person? { persons.first { $0.isNamed(trimmedName) } }

    /// Set if an alias was entered: "Grandpa is Karl."
    var aliasHint: String? {
        guard let person = enteredPerson,
              person.identifier.compare(trimmedName, options: .caseInsensitive) != .orderedSame
        else { return nil }
        return "\(trimmedName) is \(person.identifier)."
    }

    /// The entered name will create a person.
    var isNewPerson: Bool { !trimmedName.isEmpty && enteredPerson == nil }

    /// Find the faces of the picture. A single face is marked at once.
    func load() async {
        await perform {
            let path = picture.path
            image = try await Task.detached(priority: .userInitiated) {
                try ImageLoading.displayImage(at: MediaFiles.localFileURL(for: path),
                                              maxPixelSize: 1200)
            }.value
            if detector == nil { try FaceRecognition.requireModel() }
            let report = try await repository.scanFaces(
                of: [(picture.id, path)],
                detector: detector ?? FaceRecognition.detectFaces(at:))
            if let reason = report.skipped[path] { throw PicDBError.faceRecognition(reason) }
            try await reload()
            let open = faces.filter { $0.personID == nil && !$0.isIgnored }
            if faces.count == 1 { mark(faces[0].id) } else if open.count == 1 { mark(open[0].id) }
        }
    }

    private func reload() async throws {
        faces = try await repository.faces(forPicture: picture.id)
        persons = try await repository.allPersons()
        identified = try await repository.identifiedFaces()
        rejections = try await repository.rejections(forPicture: picture.id)
    }

    /// Mark a face and fill in its name, or the most similar person's
    /// (never one rejected for this face, none for a face that is not
    /// relevant).
    func mark(_ id: Int) {
        markedID = id
        suggestion = nil
        name = ""
        guard let face = marked, !face.isIgnored else { return }
        if let known = personName(of: face) {
            name = known
            return
        }
        let rejected = rejections[id] ?? []
        let best = identified
            .filter { face in face.personID.map { !rejected.contains($0) } ?? false }
            .map { ($0, FaceRecognition.similarity($0.embedding, face.embedding)) }
            .max { $0.1 < $1.1 }
        if let (match, similarity) = best, similarity >= FaceRecognition.matchThreshold,
           let person = persons.first(where: { $0.id == match.personID }) {
            suggestion = (person, similarity)
            name = person.identifier
        }
    }

    /// Store the marked face under the entered name; nil if that failed.
    /// The name or alias of a known person matches regardless of case.
    func save() async -> Person? {
        guard canSave, let face = marked else { return nil }
        let known = enteredPerson
        var saved: Person?
        await perform {
            saved = try await repository.identifyFace(face.id, as: known?.identifier ?? trimmedName)
            try await reload()
            mark(face.id)
        }
        return saved
    }

    func removeName() async {
        guard let face = marked else { return }
        await perform {
            try await repository.removeIdentification(ofFace: face.id)
            try await reload()
            markedID = face.id
            suggestion = nil
            name = ""
        }
    }

    /// Mark the marked face as not relevant (it loses its name), or take
    /// the mark back.
    func setIgnored(_ ignored: Bool) async {
        guard let face = marked else { return }
        await perform {
            try await repository.setFaceIgnored(face.id, ignored)
            try await reload()
            mark(face.id)
        }
    }

    private func perform(_ body: () async throws -> Void) async {
        isBusy = true
        errorMessage = nil
        do { try await body() } catch is CancellationError {} catch {
            errorMessage = String(describing: error)
        }
        isBusy = false
    }
}

struct PersonSheet: View {
    @State private var model: PersonIdentification
    /// Look for the person in all pictures.
    let find: (Person) -> Void
    @Environment(\.dismiss) private var dismiss

    init(picture: PictureRecord, app: AppModel, find: @escaping (Person) -> Void) {
        _model = State(initialValue: PersonIdentification(picture: picture,
                                                          repository: app.repository))
        self.find = find
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Find Person").font(.title2.bold())
            preview
                .frame(height: 380)
                .frame(maxWidth: .infinity)
            Text(hint)
                .foregroundStyle(model.errorMessage == nil ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
            PersonNameField(name: $model.name, names: PersonSearch.names(model.persons),
                            placeholder: "Name of the marked person",
                            focusID: model.markedID)
            .disabled(model.marked == nil || model.isBusy)
            HStack {
                HelpButton(topic: .persons)
                if model.marked?.personID != nil {
                    Button("Remove Name") { Task { await model.removeName() } }
                        .disabled(model.isBusy)
                }
                if let face = model.marked {
                    Button(face.isIgnored ? "Relevant" : "Not Relevant") {
                        Task { await model.setIgnored(!face.isIgnored) }
                    }
                    .help(face.isIgnored ? "Count this face again"
                          : "Ignore this face: a bystander, or no face at all")
                    .disabled(model.isBusy)
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Name") { Task { _ = await model.save() } }
                    .disabled(!model.canSave)
                Button("Save and Find Pictures") {
                    Task {
                        guard let person = await model.save() else { return }
                        dismiss()
                        find(person)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave)
            }
        }
        .padding(20)
        .frame(width: 640)
        .task { await model.load() }
    }

    private var hint: String {
        if let message = model.errorMessage { return message }
        if model.isBusy { return "Looking for faces…" }
        if model.faces.isEmpty { return "No face found in this picture." }
        guard let face = model.marked else { return "Click the face of the person." }
        if face.isIgnored, model.name.isEmpty {
            return "This face is marked as not relevant. Save a name to count it again."
        }
        if model.isNewPerson { return "This name is new: the person will be added." }
        if let alias = model.aliasHint { return alias }
        if let name = model.personName(of: face), model.enteredPerson?.id == face.personID {
            return "This face is saved as \(name)."
        }
        if let suggestion = model.suggestion, model.enteredPerson == suggestion.person {
            return "Looks like \(suggestion.person.identifier). Check the name before saving."
        }
        if let person = model.enteredPerson { return "Known person: \(person.identifier)." }
        return "Enter the name of the marked person."
    }

    @ViewBuilder
    private var preview: some View {
        if let image = model.image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .overlay {
                    GeometryReader { geometry in
                        ForEach(model.faces) { face in
                            FaceBox(name: model.personName(of: face), isIgnored: face.isIgnored,
                                    isMarked: face.id == model.markedID) { model.mark(face.id) }
                                .frame(width: face.box.width * geometry.size.width,
                                       height: face.box.height * geometry.size.height)
                                .position(x: face.box.midX * geometry.size.width,
                                          y: face.box.midY * geometry.size.height)
                        }
                    }
                }
                .overlay { if model.isBusy { ProgressView() } }
        } else if model.isBusy {
            ProgressView()
        } else {
            Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
        }
    }
}

private struct FaceBox: View {
    let name: String?
    /// Marked as not relevant: drawn dashed and dimmed.
    let isIgnored: Bool
    let isMarked: Bool
    let mark: () -> Void

    var body: some View {
        Button(action: mark) {
            Rectangle()
                .strokeBorder(isMarked ? Color.yellow : Color.white,
                              style: StrokeStyle(lineWidth: isMarked ? 3 : 2,
                                                 dash: isIgnored ? [5, 4] : []))
                .opacity(isIgnored && !isMarked ? 0.5 : 1)
                .shadow(color: .black, radius: 1)
                .contentShape(Rectangle())
                .overlay(alignment: .bottom) {
                    if let name {
                        Text(name)
                            .font(.caption)
                            .padding(.horizontal, 4)
                            .background(.regularMaterial, in: Capsule())
                            .fixedSize()
                            .offset(y: 18)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Face: \(isIgnored ? "not relevant" : name ?? "not named")")
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }
}
