---
name: picdb-ui
description: 'Develop, debug, and enhance PicDB UI components in SwiftUI (with AppKit where needed). Use when modifying the pictures, groups or tags tabs, the picture table, outlines and filters, editors and assignment checkboxes, confirmation dialogs, drag and drop, previews, or error reporting.'
user-invocable: true
---

# PicDB UI

## Structure (`swift/Sources/PicDBUI`)
- `ContentView`: the tabs (pictures, groups, tags) and the status bar.
- `AppModel` (`@Observable`, main actor):
  - the repository and its connection pool
  - master data (tags, groups, trees, parent maps)
  - counts
  - `perform { }`, which reports errors as an alert and in the log
- Pictures tab:
  - `PicturesModel` holds the filter criteria, the list, and the editor
    state (`Draft`, `AssignmentSelection` for tags and groups)
  - it also does save, delete, recalculate hash and import
  - `PicturesView` with `FilterPane`, `PictureTable` (an `NSTableView`
    wrapper), `PictureEditor` and `PicturePreview`
- Tags and groups tabs: `HierarchyBrowser` (outline, `EntryFilter`, editor
  `EntryForm`, create/move/delete), with `TagDetail` and `GroupDetail`.

## Conventions
- **Models:** they use value equality, so changed data reaches the views.
  Don't add id-only `==` to them.
- **Hierarchies:** build them with `TreeNode.forest`, and filter with
  `TreeNode.filter(matching:)`, `filter(where:)` or `filter(keeping:)`.
- **Checkboxes:** `AssignmentSelection` mirrors `Hierarchy.changed`.
  Checking adds the ancestors, unchecking removes the subtree, and a mixed
  state shows an entry only some of several owners have.
- **`NSTableView` wrapper:** never change the table from inside its delegate
  callbacks. Defer selection writes and re-sorts to the next main-loop turn.
- **Save buttons:** call `commitPendingEdits()` before reading form fields.
  `EntryForm` takes its values in `init` and keeps `.id(entry.id)`.
- **Confirmations:** deletes and moves ask first (`confirmationDialog`), as
  the Python app did.
- **Long work:** run it off the main actor (`Task.detached` for file and
  image work) and show progress where it matters (import).
- **Window snapshots:** `--snapshot` with `--snapshot-steps` is a
  development aid. Keep its automation hooks small.
