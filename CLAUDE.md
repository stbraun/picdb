CLAUDE — Repository Context

Repository: PicDB

Purpose
- PicDB is a macOS app (Swift/SwiftUI) for managing a picture collection in
  a PostgreSQL database: hierarchical tags and groups assigned to pictures,
  and persons identified by local face recognition.
- It replaced a Python/Tkinter app; the git tag `python-final` holds that
  code for reference. `docs/swift_migration_assessment.md` documents the port.

Quick facts
- Swift package: `swift/` (`swift/Package.swift`), macOS 15+, Swift 6
- App entry point: `swift/Sources/PicDB/PicDBApp.swift`
- Build tasks: `Makefile` (`make help`)
- License: see `LICENSE.txt`

Key modules and responsibilities
- `swift/Sources/PicDBCore/`: models (`Tag`, `PictureGroup`, `PictureRecord`,
  drafts `New*`), configuration (`Configuration.swift`, stored by
  `Settings.swift`), database access
  (`Repository*.swift` on PostgresNIO), hierarchy rules (`Hierarchy.swift`,
  pure functions), assignment tables (`Assignments.swift`), file helpers
  (`MediaFiles.swift`), import, rehash and hash verification
  (`MediaImport.swift`), image
  loading (`ImageLoading.swift`), log file (`LogFile.swift`)
- `swift/Sources/PicDBUI/`: SwiftUI views and view models (`AppModel`,
  `PicturesModel`, `EntryFilter`, `AssignmentSelection`); the picture list
  is an `NSTableView` wrapper (`PictureTable.swift`) or a thumbnail grid on
  `NSCollectionView` (`PictureGrid.swift`, Quick Look thumbnails); both
  subclass `PictureListCoordinator` (`PictureList.swift`: selection sync,
  sort order, context menu, Open With, Quick Look, list keys), so new list
  functions go there; the picture lists of the Tags, Groups and Persons
  tabs (`PictureSample`) get the same actions through `PictureTabLink`
  (the shared `PicturesModel`), with the delete questions of
  `PictureDeletion.swift`; Show in Picture List hands their selection to
  the Pictures tab (`PicturesModel.show(_:appending:)`, asking Replace or
  Append when its list is not empty); the tag and group trees are an
  `NSOutlineView` wrapper (`HierarchyOutline.swift`, folding state in
  `TreeOutline.swift`) because SwiftUI `List` logs AppKit reentrancy
  warnings when rows are inserted; menu-bar commands and shortcuts
  (`Commands.swift`, fed by the active tab through focused scene values);
  picture counts per tag and group (`AppModel.tagPictureCounts`,
  `groupPictureCounts`, one aggregate query each, reloaded after
  assignment changes) at the end of every outline row;
  `SettingsView`, `HelpView`, `AboutPanel` (About box: copyright in
  `PicDBVersion.copyright`, repeated in `swift/Packaging/Info.plist`)
- `swift/Sources/PicDB/`: the app (scenes: main window, Settings, Help;
  options, logging setup)
- Help window (Help > PicDB Help, ⌘?): text in
  `swift/Sources/PicDBUI/HelpContent.swift`; update it with UI changes
  (menus, shortcuts, context menu). `HelpTests` checks the shortcut table.
- Toolbar hover tips: SwiftUI `.help` does not reach the `NSToolbarItem`,
  so `ToolbarToolTips.swift` sets `toolTip` by item label; new toolbar
  items need an entry in `PicturesView.toolbarTips`.
- `swift/Sources/picdb-tool/`: maintenance commands (`hash-all`,
  `verify-hashes`, `measure-all`, `recognize-text`)

Picture discovery/import
- `PicturesModel.importNewMedia(from:recursive:)` is the UI entry point for
  importing unregistered media from a selected folder (Import New Pictures…).
- `Repository.importNewMedia` skips paths returned by `allPicturePaths()`,
  takes the first max.-records candidates by path, hashes them in parallel
  and adds them with `addPicture`. With `tagID` it assigns that tag (with
  ancestors, via `changeTags`) to all imported pictures; a missing tag sets
  `ImportReport.tagMissing` instead of failing.
- The import tag is chosen in Settings from the open database's tags (the
  section names that database; locked while the default database fields
  are edited) and stored by Save per database (`AppSettings.importTagID(for:)`, key
  `import.tag.<user@host:port/db>`), because tag ids belong to one database.
- Supported extensions (`MediaFiles.extensions`): `.jpg`, `.jpeg`, `.png`,
  `.gif`, `.bmp`, `.tif`, `.tiff`, `.webp`, `.heic`, `.heif`, `.psd`,
  `.psb`, `.mp4`, `.mpg`, and `.mov`.

The repository provides `allPicturePaths()` for bulk path comparison during
filesystem discovery. Keep this query path-only; do not hydrate complete
`PictureRecord` values or tags when checking whether files are already
registered.

File and picture sizes
- Table `picture_properties` (`scripts/migrate_picture_properties.sql`),
  `Repository+Properties.swift` (`measurePictures`, `properties(ofPicture:)`),
  `PictureMeasuring.swift` (ImageIO header, AVFoundation for videos; size
  as displayed). Stored on import, by `recalculateHash` and by
  `PicturesModel.findModified`; `picdb-tool measure-all` fills older
  pictures. Shown in the editor only (`PicturesModel.properties`), not
  loaded with `PictureRecord`. Databases without the table must keep
  working (`hasPictureProperties` before writing).

Text in pictures
- Table `picture_text` (`scripts/migrate_picture_text.sql`; `''` = analyzed,
  no text), `TextRecognition.swift` (Vision, local only; change
  `recognizerID` when the recognition changes; one recognition at a time,
  as parallel ones crashed in Apple's TextRecognition framework), `Repository+Text.swift`
  (`recognizeText` on the shared `scan` of `Repository+Scan.swift`,
  `text(ofPicture:)`). Recognized on import and after Modified Files (in the
  background, `PicturesModel.recognizeTextLater`), by `recalculateHash`, and
  on selecting a picture without text (`PicturesModel.loadText`);
  `picdb-tool recognize-text` fills older pictures.
- Corrections (popover of the editor's Text row, `PictureTextField`):
  `setText` stores them with recognizer `TextRecognition.editedID`; runs
  keep them until the file's stamp changes; `recognizeText(force:)`
  (Recognize Again) replaces them.
- Filter field Text: `PictureFilter.textWords`, every word `ILIKE` (escaped
  by `TextRecognition.patterns`). The query only names `picture_text` when
  words are given, so databases without the table keep working.

Unify numbering
- `FileNumbering.swift` (pure: pads the last digit run to the widest among
  names with the same prefix and suffix, over the whole selection; plan
  with skipped files), `Repository+Numbering.swift` (`numberingPlan`,
  `applyNumbering`: records and file renames in one transaction, renamed
  files restored on failure; never overwrites), `NumberingSheet.swift`
  (preview), `PicturesModel.numberingPlan`/`applyNumbering`. Context menu
  (`PictureListActions.unifyNumbering`) and Pictures menu.

Change paths
- Records of moved or converted files: `PathRewriting.swift` (pure; rules
  Replace Text, Regular Expression with `$1`, Change Extension; identifier
  follows when it is the file name; skips taken paths, duplicate targets
  and new non-media extensions; marks missing files), `Repository+Paths.swift`
  (`pathChangePlan`, `changePaths`: one transaction, only where path and
  identifier are still the old ones), `PathChangeSheet.swift` (live
  preview, Undo), `PicturesModel.applyPathChanges` / `undoPathChange`
  (`lastPathChange`, session only, also Pictures > Undo Path Change; every
  old and new path is logged). Never moves or renames files.

Kind of file
- The picture filter's Pictures/Videos checkboxes
  (`PictureFilter.includesPictures`/`includesVideos`) go into
  `Repository.query(_:matching:)`; videos are `MediaFiles.videoExtensions`
  (`.mp4`, `.mov`, `.mpg`), everything else counts as a picture.

Face recognition
- `FaceRecognition.swift` (Vision + InsightFace model from
  `~/Library/Application Support/PicDB/Models`, `make face-model`; never
  bundle the model: non-commercial license), `Repository+Persons.swift`,
  `PersonSheet.swift`, `PersonNameField.swift`, `PersonByNameSheet.swift`,
  `PicturesModel.findPerson`. Local only: no network code.
- Only the user identifies faces; matches are suggestions and not stored.
  Rejections (Not …) are stored per face and person (`face_rejections`).
- Faces marked Not Relevant (`ignored_faces`, `setFaceIgnored`) have no
  person, are never suggested and do not count as unnamed
  (`PictureRecord.unnamedFaces`); naming the face clears the mark, a rescan
  carries it over. Databases without the table must keep working.
- Persons tab: `PersonsView.swift` (`PersonsModel`). Names and aliases are
  unique together regardless of case (`updatePerson`, `Person.isNamed`);
  databases without `person_aliases` must keep working.
- Pass `FaceRecognition.detectFaces(at:)` by name, not as a closure in a
  default argument (crashes with Swift 6.3).
- Real-photo test: `PICDB_TEST_FACES=folder swift test --filter RealFaceTests`.

Flags
- Up to `TagFlag.limit` (5) tags with a `FlagColor`, table `tag_flags`
  (`scripts/migrate_tag_flags.sql`), `Repository+Flags.swift`; databases
  without the table have no flags. Stars: `Flags.swift` (`FlagStars`,
  `FlagPicker`, `FlaggedTags`), the flags column of the picture table, the
  badge on thumbnails (`PictureGridCell.showStars`), rows of the tag and
  group outlines. `AppModel.flags` / `groupFlagTags`; reload with
  `reloadFlags()` after changing a group's tags.
- Flags count for the whole database: database tests that set them live in
  the serialized `FlagRepositoryTests`.

Filter by content
- `ContentSearch.swift` (MobileCLIP-S0, `CLIPTokenizer.swift`, installed by
  `make content-models`, never bundled), `Repository+Content.swift`,
  `PicturesModel.loadByContent`. Local only. `EmbeddingModel.swift` and
  `Repository+Scan.swift` are shared with face recognition.
- Tests replace `ContentSearch.Engine`; change `ContentSearch.modelID` when
  the model or preprocessing changes.

Rules for the code
- Entries are identified by `id`; `identifier` is only unique among
  siblings. Models use value equality (all fields), so SwiftUI sees edits;
  compare ids to ask "same entry?".
- Assignments of tags and groups always include the ancestor chain; use the
  `Hierarchy` functions and the `Repository` methods (`changeTags`,
  `setGroups`, ...), never write assignment rows directly.
- Every repository write runs in one transaction (`transaction`); errors are
  `PicDBError` (`duplicate`, `hasChildren`, `hierarchy`, ...), shown by the
  UI through `AppModel.perform`.
- The picture editor (`PictureEditor` in `PicturesView.swift`) keeps its
  fields compact: the vertical space belongs to the tag and group outlines
  and to the preview. Rows without a value are left out (Persons, Text);
  long values take one shortened line with the whole value in a popover
  or help (`oneLineRow`, `OneLineField`), not several lines.
- Deleting files on the filesystem (`deletePicture(moveFileToTrash:)`, the
  only place; always to the Trash, never removed outright) needs an explicit
  confirmation of its own in the UI, apart from deleting the records. The
  confirmation is on by default and can be turned off in Settings
  (`AppSettings.confirmsFileDeletion`, key `confirm.fileDeletion`, stored
  by Save). New functions that delete or trash user files must follow it.
- Stored paths are not trusted to be pictures: only hand files to other
  apps (`NSWorkspace.open`, Open With, Quick Look) through
  `PictureActions.isOpenable` / `openableFiles`
  (`MediaFiles.isOpenableMedia`: media extension, regular file, also after
  resolving links), so a path to an app or a script is never launched.
- Bind values as query parameters; only fixed table/column names from the
  closed enums go into SQL with `\(unescaped:)`.
- Schema changes need both `scripts/setup_db.sql` and an idempotent
  `scripts/migrate_*.sql`.

Configuration
- Edited in PicDB > Settings… (⌘,, `SettingsView`), stored by
  `AppSettings` in the defaults domain `io.github.stbraun.picdb`; the
  password in the Keychain (service `io.github.stbraun.picdb`).
  `picdb-tool` and the dev tools read the same settings.
- With nothing stored, `./picdb_app.yaml` or `~/.picdb/picdb_app.yaml`
  (Python-era YAML) is imported once; else database `pictest`.
- Password: Keychain, else PGPASSWORD, else libpq's password file
  (`PasswordFile.swift`: PGPASSFILE or `~/.pgpass`, ignored unless 0600;
  hosts compare as written, `127.0.0.1` ≠ `localhost`).
- Options `--db --user --host --port` override for one session; Save and
  Reconnect in Settings reconnects with the stored values. Settings that are
  not about the database never reconnect: Save stores the log settings
  (`AppSettings.saveLog`), the Trash question and the import tag of the
  open database.
- Every settings change is logged (info, logger `picdb.settings`) with old
  and new values, by `AppSettings` (`changes(from:to:)`); the password only
  as set, changed or removed. Change settings through `AppSettings`, not
  by writing the defaults keys directly.
- Log file and level take effect on restart; default log file
  `~/.picdb/picdb_swift.log`.
- Tests never touch these settings: `TestDatabase.parameters` (pictest),
  `SettingsTests` use their own defaults suite and an in-memory password store.

Database & scripts
- DB setup script: `scripts/setup_db.sql`; migrations: `scripts/migrate_*.sql`
- Test DB reset: `test/cleardb.sql`
- App role: `scripts/create_app_role.sql` (`picdb_app`: rows only, via
  default privileges also on tables of later migrations). The app must
  keep working with it: no DDL, no TRUNCATE, no superuser functions;
  migrations run as the owner. The whole test suite passes as `picdb_app`.

Running locally
- `make run` (or `make run DB=name`) starts the app from the sources.
- `make install` builds `swift/dist/PicDB.app` and installs it to
  `~/Applications`, and installs `picdb-tool` to `~/.local/bin`.

Tests
- Run all tests with:

   make test

  It runs `swift test` and then `psql -U sb -d pictest -p 5432 -f test/cleardb.sql`.
- When a test run touches the database, always follow it with:

   psql -U sb -d pictest -p 5432 -f test/cleardb.sql

  The cleanup script removes `UT_*` fixtures from the join tables and then
  removes the generated `tags`, `pictures`, `groups`, and `persons` rows so
  database-backed tests stay hermetic.
- Tests use only the `pictest` database. Fixtures use a per-test prefix
  (`TestDatabase().name(...)`, `UT_<random>_`) and are deleted after each
  test, so suites can run in parallel.
- Tests live under `swift/Tests/`. Run a single suite with:

   cd swift && swift test --filter RepositoryTests

Versioning
- `swift/Config/Version.xcconfig` (`MARKETING_VERSION`,
  `CURRENT_PROJECT_VERSION`) is the single source of truth.
- Typical workflow:

  ```bash
  make bump                 # patch
  make bump PART=minor      # or PART=major, or VERSION=x.y.z
  ```

  It commits the change and tags `vX.Y.Z` (2.0.0 and 2.1.0 were tagged
  `swift-vX.Y.Z`).
- Then `make install`, push branch and tag, and publish a GitHub release
  with the zipped app (`.github/skills/picdb-release/SKILL.md`).

Notes for assistants (Claude or similar)
- Start with `swift/Sources/PicDB/PicDBApp.swift` and
  `swift/Sources/PicDBUI/ContentView.swift` to understand the runtime flow.
- Tests are good examples of expected behaviour (`RepositoryTests` for the
  database rules, `HierarchyTests` for the hierarchy rules).
- For visual checks, seed demo data with `swift/Scripts/seed_demo_pictest.sh`
  and take window snapshots with `--snapshot FILE --snapshot-steps ...`.

Contact / Maintainer
- See `README.md` for author metadata.

Database example entries
- The database schema is defined in `scripts/setup_db.sql`. Below are example SQL snippets showing how to insert common objects and link them together. These are intended as examples for psql or any SQL client against the database (e.g. `npix`).
- Always address objects and relationships by their numeric `id`; `identifier` is a display/search value and is not unique across a hierarchy.

Sample inserts

-- Tags
INSERT INTO tags (identifier, description, parent) VALUES ('nature', 'Nature photos', NULL) RETURNING id \gset tag_nature_
INSERT INTO tags (identifier, description, parent) VALUES ('landscape', 'Landscape photos', :'tag_nature_id') RETURNING id \gset tag_landscape_

-- Pictures
INSERT INTO pictures (identifier, path, description, hash) VALUES ('IMG_0001', '/path/to/IMG_0001.jpg', 'Sunset at the beach', 'a1b2c3d4e5f6...') RETURNING id \gset picture_0001_
INSERT INTO pictures (identifier, path, description, hash) VALUES ('IMG_0002', '/path/to/IMG_0002.jpg', 'Mountain view', 'f6e5d4c3b2a1...') RETURNING id \gset picture_0002_

-- Groups
INSERT INTO groups (identifier, description, parent) VALUES ('vacation', 'Vacation photos', NULL) RETURNING id \gset group_vacation_
INSERT INTO groups (identifier, description, parent) VALUES ('europe_trip', 'Europe 2020', :'group_vacation_id') RETURNING id \gset group_europe_trip_

Linking entries

-- Link a picture to a tag
INSERT INTO picture2tag (picture, tag)
   VALUES (:'picture_0001_id', :'tag_nature_id');

-- Link a picture to a group
INSERT INTO picture2group (picture, "group")
   VALUES (:'picture_0001_id', :'group_vacation_id');

-- Link a group to a tag
INSERT INTO group2tag ("group", tag)
   VALUES (:'group_vacation_id', :'tag_nature_id');

Example queries

The queries below use `identifier` only to search and display matching rows;
use the returned `id` values when passing objects to another query or join.

-- Find all pictures tagged with `nature`
SELECT p.id, p.identifier, p.path
FROM pictures p
JOIN picture2tag p2t ON p.id = p2t.picture
JOIN tags t ON p2t.tag = t.id
WHERE t.identifier = 'nature';

-- List pictures in the `vacation` group
SELECT p.id, p.identifier, p.path
FROM pictures p
JOIN picture2group p2g ON p.id = p2g.picture
JOIN groups g ON p2g."group" = g.id
WHERE g.identifier = 'vacation';

End of context
