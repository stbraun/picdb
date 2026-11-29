// State of the pictures tab: filter criteria, the listed pictures and the
// current selection. Mirrors PictureManagement / PictureFilteredTreeView.

import Foundation
import Observation
import PicDBCore

/// Include/exclude state of a tag or group in the filter pane.
public enum FilterChoice: Sendable, Equatable {
    case include, exclude

    /// Next state when the row's control is clicked: none → include →
    /// exclude → none.
    public static func next(after choice: FilterChoice?) -> FilterChoice? {
        switch choice {
        case nil: .include
        case .include: .exclude
        case .exclude: nil
        }
    }
}

@MainActor @Observable
public final class PicturesModel {
    /// What the list currently shows.
    public enum Listing: Equatable, Sendable {
        case empty, filtered, missing, duplicates, untagged

        public var title: String {
            switch self {
            case .empty: "No pictures loaded"
            case .filtered: "Filtered pictures"
            case .missing: "Missing files"
            case .duplicates: "Duplicates (same hash)"
            case .untagged: "Pictures without tags"
            }
        }
    }

    public static let defaultLimit = 500

    // Filter criteria (defaults as in the Python filter pane).
    public var pathPattern = "%"
    public var descriptionPattern = "%"
    public var limit = PicturesModel.defaultLimit
    public var tagChoices: [Int: FilterChoice] = [:]
    public var groupChoices: [Int: FilterChoice] = [:]

    public private(set) var pictures: [PictureRecord] = []
    public private(set) var listing: Listing = .empty
    public private(set) var isLoading = false
    public var selection: Set<Int> = []

    /// Groups of the single selected picture (loaded on selection).
    public private(set) var selectedGroups: [PictureGroup] = []

    private let app: AppModel
    @ObservationIgnored private var loading: Task<Void, Never>?

    public init(app: AppModel) { self.app = app }

    public var selectedPicture: PictureRecord? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return pictures.first { $0.id == id }
    }

    /// The criteria as a repository filter.
    public var filter: PictureFilter {
        func ids(_ choices: [Int: FilterChoice], _ choice: FilterChoice) -> [Int] {
            choices.filter { $0.value == choice }.map(\.key).sorted()
        }
        return PictureFilter(
            path: pathPattern.isEmpty ? "%" : pathPattern,
            description: descriptionPattern.isEmpty ? "%" : descriptionPattern,
            limit: max(limit, 0),
            groupIDs: ids(groupChoices, .include), tagIDs: ids(tagChoices, .include),
            excludedGroupIDs: ids(groupChoices, .exclude),
            excludedTagIDs: ids(tagChoices, .exclude))
    }

    // MARK: Actions (buttons of the Python control frame)

    /// "load pictures": apply the filter.
    public func load() {
        let filter = filter
        run(.filtered) { repo in try await repo.pictures(matching: filter) }
    }

    /// "find missing pictures": all pictures whose files are gone.
    public func findMissing() {
        run(.missing) { repo in
            let all = try await repo.allPictures()
            return await Task.detached(priority: .userInitiated) {
                MediaFiles.missing(all)
            }.value
        }
    }

    /// "find duplicate pictures": pictures sharing a hash.
    public func findDuplicates() {
        run(.duplicates) { repo in try await repo.duplicatePictures() }
    }

    /// "find pictures without tags", capped by the limit.
    public func findUntagged() {
        let limit = max(limit, 0)
        run(.untagged) { repo in try await repo.picturesWithoutTags(limit: limit) }
    }

    /// "reset selection": default criteria and an empty list (⌘R).
    public func reset() {
        loading?.cancel()
        pathPattern = "%"
        descriptionPattern = "%"
        limit = Self.defaultLimit
        tagChoices = [:]
        groupChoices = [:]
        pictures = []
        selection = []
        selectedGroups = []
        listing = .empty
        isLoading = false
    }

    public func cycleChoice(forTag id: Int) {
        tagChoices[id] = FilterChoice.next(after: tagChoices[id])
    }

    public func cycleChoice(forGroup id: Int) {
        groupChoices[id] = FilterChoice.next(after: groupChoices[id])
    }

    /// Load details of the selection; call when `selection` changes.
    public func selectionChanged() async {
        selectedGroups = []
        guard let picture = selectedPicture else { return }
        await app.perform {
            let groups = try await app.repository.groups(forPicture: picture.id)
            if selectedPicture?.id == picture.id { selectedGroups = groups }
        }
    }

    private func run(_ listing: Listing,
                     _ fetch: @escaping @Sendable (Repository) async throws -> [PictureRecord]) {
        loading?.cancel()
        isLoading = true
        let repository = app.repository
        loading = Task {
            await app.perform {
                let result = try await fetch(repository)
                try Task.checkCancellation()
                pictures = result
                self.listing = listing
                selection = selection.intersection(result.map(\.id))
            }
            if !Task.isCancelled { isLoading = false }
        }
    }
}
