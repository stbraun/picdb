---
name: picdb-ui
description: 'Develop, debug, and enhance PicDB UI components in SwiftUI (with AppKit where needed). Use when modifying the pictures, groups or tags tabs, the picture table, thumbnails and their context menu, outlines and filters, editors and assignment checkboxes, menus and keyboard shortcuts, the Settings or Help window, confirmation dialogs, drag and drop, previews, or error reporting.'
user-invocable: true
---

# PicDB UI

## Structure (`swift/Sources/PicDBUI`)
- `ContentView`: the tabs (pictures, groups, tags, persons) and the status bar.
- `AppModel` (`@Observable`, main actor):
  - the repository and its connection pool
  - master data (tags, groups, trees, parent maps)
  - counts: status bar, and pictures per tag and group
    (`tagPictureCounts`, `groupPictureCounts`; `reloadPictureCounts()`
    after changing assignments)
  - `perform { }`, which reports errors as an alert and in the log
- Pictures tab:
  - `PicturesModel` holds the filter criteria, the list, and the editor
    state (`Draft`, `AssignmentSelection` for tags and groups)
  - it also does save, delete, recalculate hash and import; the editor
    shows `PicturesModel.properties` (file and picture size, loaded per
    selection); the filter has Pictures/Videos checkboxes
    (`includesPictures`, `includesVideos`, on after Reset) and a Text
    field (`textWords`); the editor's Text row (`PictureTextField`, popover
    `TextCorrectionEditor`: `saveText`, `recognizeTextAgain`) shows
    `pictureText` and is left out when there is none (like Persons), loaded and if needed recognized per selection
    (`loadText`); the hash row is a `OneLineField`; `show(_:appending:)`
    takes pictures from the other tabs (listing `.collected`)
  - `PicturesView` with `FilterPane`, the picture list, `PictureEditor` and
    `PicturePreview`
  - the list is `PictureTable` (an `NSTableView` wrapper) or `PictureGrid`
    (thumbnails on `NSCollectionView`, from `QLThumbnailGenerator`, cached
    in `Thumbnails`), switched by `PictureListMode` (⌥⌘1/⌥⌘2, stored with
    `@AppStorage`)
  - both coordinators subclass `PictureListCoordinator`
    (`PictureList.swift`): selection sync, sort order (kept in
    `PictureListHandle`), the context menu (Open, Open With, Quick Look,
    Reveal, Copy Path, Find Person, the person actions Confirm as …/Not …,
    Recalculate Hash, Unify Numbering…, Delete), Home/End and paging, and
    `focus()` (Go to Picture List ⌥⌘F, after Load). Keys go through
    `handlePictureListKey` (Space, ⌘↓, ⌫, Home/End, ⌥↑/⌥↓, Page Up/Down,
    ⌃F/⌃B, ⌃Return for the context menu: `showMenuForSelection`); `QuickLookController` drives the Quick Look panel. Add list
    functions there so both views get them; `PictureListKeysTests` covers
    paging and Home/End. After a delete, `neighbor(afterRemoving:)` (in the
    order shown) gives the picture to select next
  - Find functions report progress through `PicturesModel.activity`
    (overlay with Cancel) and an empty result through `notice`
  - descriptions (pictures, tags, groups, persons): `DescriptionEditor`,
    multi-line; the picture table shows them on one line
  - persons: `PersonSheet` (mark and name a face, or mark it Not Relevant:
    dashed box, `PersonIdentification.setIgnored`; `PersonNameField` is a
    combo box completing known names, also in the group filter), `PersonByNameSheet`, and
    `PicturesModel.findPerson`/`confirmPerson`/`rejectPerson` for the
    listing `.person`; names are loaded with the pictures (`personNames`,
    icon column of the table: `PersonMark`, accent color for the listed
    person via `highlightedPersonID`, orange question-mark badge for
    unnamed faces, not counting faces marked as not relevant)
  - flags: `Flags.swift` (`FlagStars`, `FlaggedTags`, `FlagPicker`); the
    flags column of the table (hidden without flags, one slot per flag),
    a star badge on thumbnails (only the set stars), stars in the tag and
    group outline rows. Rows read `app.flags` in the view body, not in the
    row closure, or they are not redrawn when flags change
  - picture counts: `PictureCountLabel` at the end of every tag and group
    outline row (`AssignmentOutline(counts:)`, `HierarchyChooser`,
    `HierarchyBrowser.pictureCounts`); pass `app.tagPictureCounts` from the
    view body, like the flags. The table's Tags column
    (`PictureListColumn.tagCountID`) counts the loaded tags
- Persons tab: `PersonsView` with `PersonsModel`, `PersonForm` and
  `PersonPictures`; a flat `HierarchyOutline`. Changes go through
  `PicturesModel.updatePerson`/`deletePerson`, which also update the
  Pictures tab. `PicturesModel.requestedPerson` opens the name search there.
- Tags and groups tabs: `HierarchyBrowser` (outline, `EntryFilter`, editor
  `EntryForm`, create/move/delete), with `TagDetail` and `GroupDetail`;
  their `PictureSample` shows the first pictures as table or thumbnails
  (`PictureListModeControls`, choice shared by both tabs). With a
  `PictureTabLink` (from `ContentView`) its context menu has the Pictures
  tab's items: Find Person…, Recalculate Hash, Unify Numbering… and
  Delete… go through `PicturesModel.delete(_:moveFilesToTrash:)`/
  `recalculateHashes(of:)`/`numberingPlan(for:)`, and
  in the Persons tab Not … through `rejectPerson(_:confirmedIn:)`; the
  delete questions are the shared `pictureDeletionDialogs` modifier. Show
  in Picture List (menu item and button) asks Replace/Append when the
  Pictures tab's list is not empty, then calls `show(_:appending:)`. The
  filter (`EntryQuery`) can ask for entries without pictures; ⌘L applies it
  (`HierarchyCommandContext.applyFilter`). `EntryForm` focuses the
  identifier of a new entry.
  `ContentView` owns the `PicturesModel` and passes it to `PicturesView`;
  `TagsView`/`GroupsView` get an `addToPictureFilter` closure
  (`requireTag`/`requireGroup`) for the context menu item "Add to Picture
  Filter" and ⇧⌘L (`HierarchyCommandContext.addSelectionToPictureFilter`).
  `HierarchyChooser` unfolds the parents of newly chosen entries.
- Tag and group trees everywhere (tabs, `FilterPane`, `PictureEditor`):
  `HierarchyOutline`, an `NSOutlineView` wrapper with SwiftUI rows hosted in
  the cells, optional selection, context menu (`OutlineMenuItem`), ⌫ and
  drag-to-move. Folding is kept in `OutlineFolding` (`TreeOutline.swift`,
  with `FoldButton`): a full tree starts folded, a reduced one (search,
  filter, "assigned only") unfolded.
- Menu bar: `PicDBCommands` (`Commands.swift`). Each tab publishes a
  command context with `.focusedSceneValue` only while it is the active tab
  (`isActive`), so other tabs' commands are disabled.
  ⌘R is one item for all tabs (`HierarchyCommandContext.reset`), and so is
  ⌘L (Load Pictures, or Apply Filter in the Groups and Tags tabs).
- Groups that lose their last picture (editor save, deleting pictures):
  `PicturesModel.emptiedGroups` from `Hierarchy.emptied` (count before and
  after; subgroups first, none whose subgroups stay); `ContentView` asks
  and calls `deleteEmptiedGroups(_:)` with the groups taken when the
  button is pressed.
- `SettingsView` (Settings scene, `AppSettings`) and `HelpView` (Help
  window; text in `HelpContent.swift`, `HelpButton` opens a topic).
  The settings are a `Draft` with Revert. The database fields are the
  default database; Save and Reconnect is enabled only when they changed
  or command-line overrides are in effect. Save stores the rest without
  reconnecting (`saveGeneral`): log (`AppSettings.saveLog`), Trash
  question, and the import tag of the open database: Settings gets the
  running `AppModel` for its tags, the section header names that database,
  and the picker is locked while the database fields differ from the
  stored ones (that database's tags are not loaded). `AppSettings`
  logs every change (logger `picdb.settings`).
- Open, Open With and Quick Look go through `PictureActions.isOpenable`/
  `openableFiles` (`MediaFiles.isOpenableMedia`: media extension, regular
  file, also after resolving links); other paths are refused with an
  alert, so a stored path to an app or a script is never launched.
- Unify Numbering…: `NumberingSheet` (old → new names, skipped files with
  reasons) on a `FileNumbering.Plan`; refused while the editor has unsaved
  changes of a renamed picture; afterwards list and editor are reloaded.
- Toolbar hover tips: `ToolbarToolTips` sets `NSToolbarItem.toolTip` by
  label from `PicturesView.toolbarTips`; keep `.help` too (accessibility).
- The editor shows identifier and ID in one row.
- Deleting files on disk (to the Trash) always asks for a confirmation of
  its own, unless the user turned it off in Settings
  (`AppSettings.confirmFileDeletionKey`, read with `@AppStorage(…, store:
  AppSettings.defaults)`).

## Conventions
- **Models:** they use value equality, so changed data reaches the views.
  Don't add id-only `==` to them.
- **Hierarchies:** build them with `TreeNode.forest`, and filter with
  `TreeNode.filter(matching:)`, `filter(where:)` (keeps the matches'
  subtrees) or `filter(keeping:)` (only the given entries and their
  ancestors, e.g. "assigned only").
- **Checkboxes:** `AssignmentSelection` mirrors `Hierarchy.changed`.
  Checking adds the ancestors, unchecking removes the subtree, and a mixed
  state shows an entry only some of several owners have.
- **`NSTableView`/`NSOutlineView` wrappers:** never change the table from
  inside its delegate callbacks. Defer selection, folding and re-sort writes
  to the next main-loop turn, and apply them to the state of that turn, not
  a precomputed one: unfolding an entry also reports the children
  NSOutlineView reopens, and precomputed writes would overwrite each other.
  Don't use SwiftUI `List` for trees: inserting
  rows makes AppKit log "reentrant operation in its NSTableView delegate".
- **Hosted rows:** `NSTableView` only passes clicks to cell views that accept
  them; `RowHostingView.takesClicks` lets checkbox rows get them, while
  selectable rows leave them to the outline. Pin hosted views to the full
  cell height, or they cannot be clicked.
- **Save buttons:** call `commitPendingEdits()` before reading form fields.
  `EntryForm` takes its values in `init` and keeps `.id(entry.id)`.
- **Confirmations:** deletes and moves ask first (`confirmationDialog`), as
  the Python app did.
- **Long work:** run it off the main actor (`Task.detached` or nonisolated
  async functions for file and image work), show progress where it matters
  (import, Find) and let it be cancelled.
- **Shortcuts:** add them in `Commands.swift` and list them in
  `HelpContent.shortcuts` (`HelpTests` checks the menu ones). Avoid menu
  shortcuts that text fields need (⌘⌫); handle such keys in the list views.
- **Help:** update `HelpContent.swift` with every visible UI change.
- **Window snapshots:** `--snapshot` with `--snapshot-steps` is a
  development aid. Keep its automation hooks small.
- **Checking menus:** hand-made `NSEvent`s or `performKeyEquivalent` skip
  SwiftUI's menu update; post real key events (`CGEvent.postToPid`) when a
  temporary snapshot hook must test a shortcut. Running the app reads the
  real settings domain; back it up and restore it around such runs.
