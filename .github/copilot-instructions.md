# PicDB Development Guidelines

PicDB is a macOS app in Swift/SwiftUI (`swift/`, a Swift package) on a
PostgreSQL database. The former Python app is gone; the git tag
`python-final` keeps it for reference.

## Build & Environment
- Swift 6, macOS 15+, Xcode 26. Use the Makefile: `make build`, `make run`,
  `make test`, `make app`, `make install` (`make help` lists all).

## Testing & Database
- Run tests via `make test`; it ends with
  `psql -U sb -d pictest -p 5432 -f test/cleardb.sql`.
- Tests use the `pictest` database only; never run tests or cleanup against
  `npix` (the real library) or `mypics`.
- The server wants a password over TCP (`scram-sha-256`): `swift test`
  connects as `sb` and finds the password in `~/.pgpass`
  (`PasswordFile.swift`, libpq's rules); `psql` uses the socket (`peer`).
- Fixtures carry a per-test `UT_<random>_` prefix (`TestDatabase` in
  `swift/Tests/Support`) and are deleted after each test.
- See skill `picdb-testing` for testing details.

## UI Architecture
- Views and view models live in `swift/Sources/PicDBUI`; the app target only
  wires them up.
- The picture list is an `NSTableView` wrapper (`PictureTable`) or a
  thumbnail grid on `NSCollectionView` (`PictureGrid`); both subclass
  `PictureListCoordinator` (`PictureList.swift`), which owns selection,
  sort order, context menu, Quick Look and list keys, so new list functions
  go there. The picture lists of the Tags, Groups and Persons tabs
  (`PictureSample`) get the same actions through `PictureTabLink` (the
  shared `PicturesModel`); delete questions are in `PictureDeletion.swift`. The tag and group trees are an `NSOutlineView` wrapper (`HierarchyOutline`, fed by
  `TreeNode`, folding state `OutlineFolding`). Don't use SwiftUI `List` for
  them: inserting rows makes AppKit log reentrancy warnings.
- Report errors through `AppModel.perform`, which shows an alert and logs.
- Menu-bar commands and shortcuts are in `Commands.swift`; the active tab
  publishes its actions as focused scene values.
- Settings (⌘,) are stored by `AppSettings` (defaults domain
  `io.github.stbraun.picdb`, password in the Keychain); there are no
  configuration files any more. The import tag is stored per database
  (`AppSettings.importTagID(for:)`), as tag ids belong to one database.
  Change settings only through `AppSettings`, which logs every change (the
  password only as changed). Password order, as in libpq: Keychain, then
  `PGPASSWORD`, then `~/.pgpass` (ignored unless 0600). Only database changes reconnect (Save and
  Reconnect); Save stores the rest: log settings, Trash question and the
  import tag of the open database (named in Settings).
- The picture editor keeps its fields compact for the outlines and the
  preview: rows without a value (Persons, Text) are left out, long values
  take one shortened line.
- Persons have their own tab (`PersonsView`); aliases count as names
  everywhere (`PersonSearch`, `Person.isNamed`).
- The Help window's text (`HelpContent.swift`) must follow UI changes.
- Stored paths are not trusted to be pictures: hand files to other apps
  (Open, Open With, Quick Look) only through `PictureActions.isOpenable` /
  `openableFiles` (`MediaFiles.isOpenableMedia`), never an app or script.
- Toolbar icons get their hover tips from `PicturesView.toolbarTips`
  (`ToolbarToolTips.swift`); SwiftUI's `.help` does not reach the toolbar.
- Unify Numbering… (`NumberingSheet`, `PicturesModel.numberingPlan`/
  `applyNumbering`) pads the last number of the selected file names; it
  shows the renames first.
- Change Paths… (`PathChangeSheet`, `PicturesModel.pathChangePlan`/
  `applyPathChanges`/`undoPathChange`) rewrites stored paths of moved or
  converted files with a live preview; only records change, never files.
- Destructive actions and moves ask for confirmation (`confirmationDialog`).
  Groups that lose their last picture are offered for deletion
  (`PicturesModel.emptiedGroups`, `Hierarchy.emptied`, asked in `ContentView`).
- Dialogs and new-entry forms set the keyboard focus to the first field
  (`@FocusState`); without fields, make the first button the default one.
  Deleting files on disk (always to the Trash) asks once more, unless the
  user turned that off in Settings (`AppSettings.confirmsFileDeletion`).
- Picture counts of tags and groups are cached in `AppModel`
  (`tagPictureCounts`, `groupPictureCounts`); reload them after changing
  assignments.
- See skill `picdb-ui` for UI conventions.

## Persistence & Performance
- Database access lives in `swift/Sources/PicDBCore/Repository*.swift`
  (PostgresNIO). Each write is one transaction.
- Load related data in batches (`withTags`, `pictures(ids:)`,
  `groupIDs(forPictures:)`), never one query per row.
- Entries are identified by `id`; `identifier` is only unique among
  siblings. Models use value equality.
- Assignments always include the ancestor chain; use the `Hierarchy`
  functions and repository methods, never raw assignment inserts.
- Schema changes need both `scripts/setup_db.sql` and an idempotent
  `scripts/migrate_*.sql`.
- The app connects as `picdb_app` (`scripts/create_app_role.sql`): rows
  only, so no DDL, TRUNCATE or superuser functions in app code; migrations
  run as the table owner.
- Renaming files (`Repository+Numbering`, the only place): records and file
  renames in one transaction, never overwriting, renamed files restored on
  failure; `FileNumbering` plans it without touching the disk.
- Face recognition is local only (Vision plus an InsightFace model installed
  by `make face-model`; never bundle the model, its license is
  non-commercial). Only the user identifies or rejects faces, or marks
  them as not relevant (`ignored_faces`); matches are not stored.
- The filter by content (`ContentSearch`) is local only, too; its models are
  installed by `make content-models`.
- Flags: up to five tags with a color per database (`tag_flags`,
  `Repository+Flags`); databases without the table have no flags.
- File and picture sizes (`picture_properties`, `Repository+Properties`,
  `PictureMeasuring.swift`): stored on import, by Recalculate Hash and
  Modified Files, filled for older pictures by `picdb-tool measure-all`;
  shown in the editor only. Databases without the table show no sizes.
- Text in pictures (`picture_text`, `TextRecognition.swift`,
  `Repository+Text`): Vision on the Mac, one recognition at a time;
  stored on import, by Recalculate Hash, Modified Files and on selection,
  filled for older pictures by `picdb-tool recognize-text`. Filter field
  Text (`PictureFilter.textWords`, every word, any case); corrections from
  the editor are kept until the file changes (recognizer `edited`).
  Databases without the table keep working.
- The picture filter can leave out pictures or videos
  (`PictureFilter.includesPictures`/`includesVideos`; videos by extension,
  `MediaFiles.videoExtensions`).
- See skill `picdb-persistence` for persistence rules.

## Releases & Packaging
- `make bump` (PART=minor|major, VERSION=x.y.z) changes
  `swift/Config/Version.xcconfig`, commits and tags `vX.Y.Z`.
- `make app` builds `swift/dist/PicDB.app` with the hardened runtime
  (ad hoc unless `PICDB_SIGN_IDENTITY` names a certificate; only then does
  macOS enforce it); `make install` installs it to `~/Applications`.
- Releases end with a GitHub release carrying the zipped app.
- See skill `picdb-release` for release procedures.
