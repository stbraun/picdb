# PicDB

PicDB is a macOS app for organizing a picture collection in a PostgreSQL
database. You assign hierarchical tags to your pictures, and collect them in
groups. The files themselves stay where they are.

PicDB is written in Swift and SwiftUI (`swift/`). Until version 1.12.1 it was
a Python/Tkinter app. That code was removed after the port; the git tag
`python-final` marks its last state (see [History](#history)).

## Features

- **Pictures:**
  - **Filter** on path and description (SQL `LIKE` patterns), on the kind
    of file (pictures, videos or both) and max. records, plus tag and group outlines where each entry is *not used*,
    *required* or *excluded* (excluding an entry also excludes its subtree).
    **Content** finds pictures by a description of what they show (in
    English, e.g. *beach at sunset*), the best matches first. Pictures are
    analyzed on this Mac only. **Text** finds pictures by the text in them
    (signs, labels, screenshots): every word must occur, in any case. The
    text is recognized on this Mac on import, after changes to the file,
    when a picture is selected, and for older pictures by
    `picdb-tool recognize-text`.
    The toolbar finds missing files, modified files (the file no longer
    matches its stored SHA-256), duplicates (same SHA-256) and pictures
    without tags, with a progress bar and Cancel, and says so when nothing
    is found.
  - **List** as a table with sortable columns (identifier, number of tags,
    path, description; an icon in the first column marks identified persons,
    colored for the listed person, with an orange question mark when other faces
    are not named yet; faces marked as not relevant do not count) or
    as thumbnails of adjustable size (⌥⌘1 / ⌥⌘2); both share order, selection, context menu and keys. Double-click opens a
    picture; Home/End (⌥↑/⌥↓) jump to the first or last picture, Page
    Down/Up (⌃F/⌃B) scroll one page, moving the selection along.
    **Go to Picture List** (⌥⌘F) and Load Pictures move the keyboard
    focus to the list, selecting the first picture if none is selected.
    The context menu (Control-click, or ⌃Return at the selection) has Open, Open With
    (registered apps, default first), Quick Look (also Space), Reveal in
    Finder, Copy Path, Find Person, Recalculate Hash, Unify Numbering, Change
    Paths and Delete; for a person's pictures also Confirm as … and Not ….
  - **Unify Numbering…** (context menu, Pictures menu) gives the numbers in
    the selected file names the same number of digits, so they sort
    correctly: `img-1`, `img-10`, `img-100` become `img-001`, `img-010`,
    `img-100`. Only the last number changes, padded to the longest among
    names with the same text around it; a sheet shows the new names first.
    Paths follow, and identifiers that were the file name.
  - **Change Paths…** (context menu, Pictures menu) points the selected
    pictures to files that were moved or converted: replace a text or a
    regular expression (`$1` for groups) in their paths, or change the file
    extension. Identifiers that were the file name follow. A preview marks
    the changed part of every path and pictures without a file at the new
    path (left out unless included); hashes can be recalculated for
    converted files. **Undo** restores paths, identifiers and hashes; only
    the records change, never the files.
  - **Find Person…** (context menu, ⇧⌘P) finds the faces in a picture,
    asks for the name of the marked one (completing known names while you
    type), stores the person, and lists
    pictures showing the same person. Suggestions are stored only after
    **Confirm as …** in the context menu; **Not …** rejects
    them, so they are not suggested again. **Not Relevant** marks a face
    as a bystander or no face at all: it is neither suggested nor counted
    as not named. Faces are recognized on this Mac only.
  - **Find Person by Name…** (⌥⌘P) lists the pictures of a person named
    before, optionally without searching new and changed pictures first.
  - **Editor**, for one picture: identifier and ID (one row), path, description (two
    lines visible), the names of identified persons, file size and picture
    size (width × height), the recognized text and the hash (one line each;
    a click shows all of it), and tag/group checkboxes. Persons and text
    appear only when the picture has some, leaving room for the tags. The text can be
    corrected in its popover; corrections stay until the file changes.
    Descriptions of pictures, tags, groups and persons can have several
    lines.
  - **Editor**, for several pictures: only the checkboxes, for mass
    assignment. An entry that only some of the pictures have shows a dash.
  - Assigning an entry also assigns its ancestors; removing it also removes
    its subtree.
  - **Import** of new media from a folder, with or without subfolders. Files
    are hashed in parallel for duplicate detection. Imported pictures get
    the tag chosen in Settings (and its parent tags), if any.
  - **Delete** removes the records, and optionally moves the files to the
    Trash. Moving files to the Trash needs a second confirmation, unless
    it is turned off in Settings. When a group loses its last picture
    (deleted, or removed in the editor), PicDB offers to delete the group.
    Afterwards the next picture in the list is selected, so you can go on
    with the keyboard.
  - **Preview** with EXIF orientation and color profiles applied, including
    HEIC and PSD. MP4 and MOV play inline.
- **Tags and groups:** an outline with descriptions, a quick search, and a
  filter: identifier and description patterns, max. records, and entries
  without pictures (to find unused tags and groups), plus required tags for
  groups, and a person identified in the group's pictures.
  - Every tag and group outline shows the number of pictures of each entry
    (subtree included), loaded with one aggregate query and reloaded after
    changes.
  - Every tag and group outline folds: triangles, ⌥-click for a subtree,
    ← →, and an Expand All / Collapse All button. Search results and
    assigned entries are shown unfolded.
  - Create, edit and delete entries. Entries with children cannot be
    deleted.
  - Move an entry by dragging it onto another one, after a confirmation.
  - A group's tags are edited in its editor.
  - **Flags**: up to five tags, each with a color (tag details or context
    menu), stored in the database. Pictures (table and thumbnails) and
    groups with a flagged tag, or a tag below it, show a star in its color.
  - **Add to Picture Filter** (context menu, or ⇧⌘L for the selected
    entry) makes a tag or group required in the Pictures filter.
  - The details show an entry's path, picture count and first pictures,
    as a table or as thumbnails, with the context menu of the Pictures tab
    (also for a person's confirmed pictures, plus **Not …**). **Show in
    Picture List** hands the selected pictures to the Pictures tab for
    editing, replacing or appending to its list.
  - ⌘L applies the filter, as it loads pictures in the Pictures tab.
- **Persons** (⌘4): the identified persons with name, description, aliases
  and confirmed pictures; edit or delete them. An alias works wherever a
  name is entered.
- **Menus and keyboard shortcuts** for the main functions, e.g. ⌘1–⌘4 for
  the tabs, ⌘L to load (or to apply the tag or group filter), ⌘F for the filter, ⌘R to reset it, ⇧⌘M/⇧⌘H/⇧⌘D/⇧⌘U for the
  Find functions, ⇧⌘P and ⌥⌘P to find persons, ⌘I to import, ⌘N for a new tag or group, ⇧⌘L to add the selected tag
  or group to the picture filter, ⌫ to delete.
- **Settings** (⌘,): the default database (password in the Keychain) with
  a connection test, the log file, whether PicDB asks before moving files
  to the Trash (on by default) and the tag for imported pictures, which
  belongs to the open database (named in Settings). Save and Reconnect
  switches to a changed default database at once; Save stores the other
  settings without reconnecting. Every change is written to the log file.
- **Help** (⌘?): a searchable help window, including all shortcuts.
- Dialogs start with the keyboard focus where input begins, e.g. the
  identifier of a new tag or group; Return in the import window chooses the
  folder, imports, and closes it when done.
- **Status bar:** version, database, counts and memory.

Supported media: `.jpg .jpeg .png .gif .bmp .tif .tiff .webp .heic .heif
.psd .psb .mp4 .mov .mpg`.

## Requirements

- macOS 15 or later; Xcode 26 / Swift 6 to build
- PostgreSQL 15 or later. The schema uses `UNIQUE NULLS NOT DISTINCT`;
  development uses 17.

## Setup

1. Create the database with `scripts/setup_db.sql`. Older databases are
   updated with the idempotent `scripts/migrate_*.sql` scripts:

   ```bash
   psql -U sb -d <database> -p 5432 -f scripts/migrate_unique_nulls_not_distinct.sql
   ```

   these scripts, in this order, add the tables for face recognition and
   aliases of persons:

   ```bash
   psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_persons.sql
   psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_face_rejections.sql
   psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_person_aliases.sql
   psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_ignored_faces.sql
   ```

   For face recognition, also install its model once with
   `make face-model` (needs Python 3.12 and downloads about 128 MB plus
   conversion tools), or copy ImageSearch's compiled model:

   ```bash
   make face-model MODEL=path/to/InsightFace-MBF.mlmodelc
   ```

   It goes to `~/Library/Application Support/PicDB/Models`. The InsightFace
   model is for **non-commercial research use only**, so it is neither in
   this repository nor in the app. PicDB itself downloads nothing.

   For flags, run `scripts/migrate_tag_flags.sql` in the same way; without
   it, PicDB works without flags.

   For file and picture sizes in the editor, run
   `scripts/migrate_picture_properties.sql` in the same way, then measure
   the pictures registered so far once with `make measure-all DB=name`.
   Without the table, the editor shows no sizes.

   For the text in pictures (filter field **Text**), run
   `scripts/migrate_picture_text.sql` in the same way, then analyze the
   pictures registered so far once with `make recognize-text DB=name`.
   Recognition uses Apple's Vision on the Mac; nothing to install.

   For the filter by content, run `scripts/migrate_picture_content.sql` in the
   same way and install its models once (about 100 MB, needs Xcode), or copy
   ImageSearch's compiled models:

   ```bash
   make content-models
   make content-models MODELS=path/to/ImageSearchCore/Resources/Models
   ```

   MobileCLIP-S0 is under the Apple Sample Code License, the CLIP tokenizer
   files under MIT; they are neither in this repository nor in the app.

2. Configure the database in **PicDB > Settings…** (⌘,): database, user,
   password (optional, kept in the Keychain; PGPASSWORD and `~/.pgpass`
   work, too, as for psql), host
   and port, plus log file and level. **Test Connection** checks them;
   **Save and Reconnect** stores them and switches the open window to that
   database. **Save** stores changed log settings only, without
   reconnecting. On the first start, an existing `~/.picdb/picdb_app.yaml` (or
   `./picdb_app.yaml`) of the Python app is imported once; without one,
   PicDB starts on `pictest`.

   The command-line options `--db`, `--user`, `--host` and `--port`
   override the settings for one session. A password is never given on the
   command line.

   Let PicDB connect as a role that may only read and write rows, not as
   the owner of the tables or a superuser: `scripts/create_app_role.sql`
   creates `picdb_app` with exactly those rights (run it per database as
   the owner, then set its password with `\password picdb_app`). On the
   server, avoid `trust` in `pg_hba.conf`: with it every local process can
   connect as any role, superusers included. Use `peer` for the Unix
   socket and `scram-sha-256` for TCP. `swift test` and `picdb-tool` then
   find their passwords in `~/.pgpass` (one line per role, e.g.
   `127.0.0.1:5432:*:sb:…`; `chmod 600`).

3. Install the app: download `PicDB-X.Y.Z.zip` from the
   [releases](https://github.com/stbraun/picdb/releases) and move
   `PicDB.app` to Applications (it is not notarized: Control-click it and
   choose *Open* on the first start), or build it from the sources:

   ```bash
   make install    # builds swift/dist/PicDB.app, installs ~/Applications/PicDB.app
                   # and picdb-tool as ~/.local/bin/picdb-tool
   ```

## Usage

```bash
make open DB=npix          # open the installed app on a database (default mypics)
make run DB=pictest        # run from the sources (debug build)
make hash-all DB=npix      # hash every picture file and store it
make hash-all DB=npix PATH_PATTERN='%/2024/%'   # only matching paths
make verify-hashes DB=npix # list pictures whose file changed since hashing
make measure-all DB=npix   # store file and picture sizes of every picture
make measure-all DB=npix MISSING=1   # only of pictures without them
make recognize-text DB=npix          # store the text found in every picture
```

- **Opening the app:** from Finder or the Dock, PicDB opens the database
  from its settings. `make open` runs
  `swift/Scripts/open_picdb.sh`, which opens a new instance so that `--db`
  applies even if PicDB is already running.
- **Arguments of `picdb-tool`:** `DATABASE`, `--user`, `--host` and
  `--port` override the app's settings. `--path PATTERN` limits a command
  to the pictures whose stored path matches an SQL `LIKE` pattern (`%` any
  characters, `_` one character; quote it for the shell), e.g.
  `--path '/Volumes/pics/2024/%'` for a folder and its subfolders or
  `--path '/Volumes/pics/a.jpg'` for one file; the default `%` selects all
  pictures. A path given without `--path` is refused, not taken as a
  database name. `picdb-tool` without arguments prints all options.
- **`hash-all`** runs `picdb-tool hash-all [DATABASE] [--path PATTERN]
  [--jobs N]`. It lists skipped files with the reason.
- **`verify-hashes`** runs `picdb-tool verify-hashes` with the same
  arguments. It changes nothing: it prints `id<TAB>path` of every picture
  whose file no longer matches its stored hash, reports unreadable files and
  pictures without a hash on stderr, and exits with status 1 if it found
  modified pictures. In the app, **Find Modified Files** (⇧⌘H) lists them.
- **`measure-all`** runs `picdb-tool measure-all [DATABASE] [--path PATTERN]
  [--jobs N] [--missing]`. It stores the file size and the picture size
  (width × height, as displayed) of each picture, for pictures registered
  before PicDB measured them; `--missing` skips those already measured.
  Only file headers are read. New imports, **Recalculate Hash** and
  **Find Modified Files** keep the sizes current.
- **`recognize-text`** runs `picdb-tool recognize-text [DATABASE] [--path
  PATTERN] [--jobs N]`. It recognizes the text in each local image and
  stores it for the filter field **Text**; videos are left out. Pictures
  whose file has not changed since their last analysis are skipped, so an
  interrupted run continues where it stopped; text corrected in the editor
  is kept until its file changes. It takes about a second per picture. New imports, **Recalculate Hash**, **Find Modified Files** and
  selecting a picture keep the text current.
- **`picdb-tool`** is installed by `make install` to `~/.local/bin`
  (`BINDIR=…` changes it), so e.g. `picdb-tool verify-hashes npix` works
  from any shell. The make targets above run it from the sources instead.
- **Log file:** `~/.picdb/picdb_swift.log`, rotated at 10 MB with three
  backups. Warnings and errors also go to stderr. The app logs its start,
  imports, deletions and every error it shows.

## Development

```bash
make build     # debug build of the Swift package
make test      # all tests, then test/cleardb.sql on pictest
make app       # release build of swift/dist/PicDB.app, hardened runtime
               # (signed ad hoc unless PICDB_SIGN_IDENTITY names a certificate)
make bump      # 1.2.3 -> 1.2.4 (PART=minor|major or VERSION=x.y.z)
make help      # all targets
```

| Target (`swift/`) | Purpose |
|---|---|
| `PicDB` | The macOS app: scenes (main window, Settings, Help), command-line options, logging setup |
| `PicDBUI` | SwiftUI views and view models, menu commands, Settings and Help; the picture list uses `NSTableView` |
| `PicDBCore` | Models, configuration, `Repository` on PostgresNIO (reads, writes, hierarchy rules), file helpers, import, face recognition, ImageIO loading, log file |
| `picdb-tool` | Maintenance commands (`hash-all`, `verify-hashes`, `measure-all`, `recognize-text`) |
| `PicDBCoreTests`, `PicDBUITests` | Swift Testing: pure rules, database tests against `pictest`, view models, the editor in a hosted window |
| `picdb-spike`, `PicDBListBench` | Measurement tools from the port's trial phase |

- **Tests:**
  - Only `pictest` is used.
  - Each test creates fixtures with its own `UT_<random>_` prefix and
    deletes only those afterwards (`swift/Tests/Support`), so suites run in
    parallel.
  - `make test` runs `test/cleardb.sql` (all `UT_` rows) at the end.
- **Version:** `swift/Config/Version.xcconfig` (`MARKETING_VERSION`,
  `CURRENT_PROJECT_VERSION`) is the only source.
  - Packaging writes it into `Info.plist`; unpackaged runs show "dev".
  - `make bump` changes it, raises the build number, commits and tags
    `vX.Y.Z`. It refuses a dirty working tree.
  - Releases: push branch and tag, then publish a GitHub release with the
    zipped app; the steps are in `.github/skills/picdb-release/SKILL.md`.
- **Signing:** ad hoc, which is enough on this Mac. Other Macs need a
  Developer ID and notarization.
- **Demo data and window snapshots** for visual checks:

  ```bash
  swift/Scripts/seed_demo_pictest.sh /System/Library/Desktop\ Pictures/*.heic
  swift/.build/debug/PicDB --db pictest --snapshot /tmp/shot.png --snapshot-steps load,select:1
  make cleardb
  ```

  `--snapshot-steps` also takes `tab:groups`, `tab:tags`, `tab:persons`, `select:N` and
  `select:N-M`.
- **Core API:**

  ```swift
  let config = try AppSettings.load()   // the app's settings
  try await Repository.withRepository(config.database) { repo in
      let root = try await repo.addTag(NewTag(identifier: "nature"))
      let child = try await repo.addTag(NewTag(identifier: "landscape", parentID: root.id))
      var picture = try await repo.addPicture(NewPicture(identifier: "IMG_1", path: "/p/IMG_1.jpg"))
      picture.tags = [child]
      picture = try await repo.savePicture(picture)   // tags: nature, landscape
      let found = try await repo.pictures(matching: PictureFilter(tagIDs: [root.id]))
  }
  ```

  Models: `Tag`, `PictureGroup` and `PictureRecord` (persisted, always with
  an `id`, value equality), and the drafts `NewTag`, `NewGroup` and
  `NewPicture`. Errors: `PicDBError`.

## Database

```mermaid
erDiagram
      PICTURES {
         INTEGER id PK
         TEXT identifier
         TEXT path
         TEXT description
         TEXT hash
      }
      TAGS {
         INTEGER id PK
         TEXT identifier
         TEXT description
         INTEGER parent FK
      }
      GROUPS {
         INTEGER id PK
         TEXT identifier
         TEXT description
         INTEGER parent FK
      }
      PERSONS {
         INTEGER id PK
         TEXT identifier
         TEXT description
      }
      FACE_SCANS {
         INTEGER picture PK
         TEXT model
         TEXT stamp
      }
      FACES {
         INTEGER id PK
         INTEGER picture FK
         INTEGER person FK
         FLOAT x
         FLOAT y
         FLOAT width
         FLOAT height
         BYTEA embedding
      }
      PICTURE_CONTENT {
         INTEGER picture PK
         TEXT model
         TEXT stamp
         BYTEA embedding
      }
      PICTURE_PROPERTIES {
         INTEGER picture PK
         BIGINT file_size
         INTEGER width
         INTEGER height
      }
      PICTURE_TEXT {
         INTEGER picture PK
         TEXT recognizer
         TEXT stamp
         TEXT text
      }
      TAG_FLAGS {
         INTEGER tag PK
         TEXT color
         INTEGER position
      }
      PERSON_ALIASES {
         TEXT alias PK
         INTEGER person FK
      }
      FACE_REJECTIONS {
         INTEGER face FK
         INTEGER person FK
      }
      IGNORED_FACES {
         INTEGER face PK
      }
      PICTURE2TAG {
         INTEGER picture FK
         INTEGER tag FK
      }
      PICTURE2GROUP {
         INTEGER picture FK
         INTEGER group FK
      }
      GROUP2TAG {
         INTEGER group FK
         INTEGER tag FK
      }

      PICTURES ||--o{ PICTURE2TAG : has
      TAGS ||--o{ PICTURE2TAG : tagged_by
      PICTURES ||--o{ PICTURE2GROUP : member_of
      GROUPS ||--o{ PICTURE2GROUP : contains
      GROUPS ||--o{ GROUP2TAG : has
      TAGS ||--o{ GROUP2TAG : tagged_by
      PICTURES ||--o| PICTURE_CONTENT : shows
      PICTURES ||--o| PICTURE_PROPERTIES : measured
      PICTURES ||--o| PICTURE_TEXT : contains
      PICTURES ||--o| FACE_SCANS : scanned
      FACE_SCANS ||--o{ FACES : found
      FACES ||--o{ FACE_REJECTIONS : rejected
      PERSONS ||--o{ FACE_REJECTIONS : rejected
      FACES ||--o| IGNORED_FACES : ignored
      PERSONS ||--o{ PERSON_ALIASES : has
      PERSONS ||--o{ FACES : identified_as
      TAGS ||--o| TAG_FLAGS : flagged
      TAGS ||--o{ TAGS : parent_child
      GROUPS ||--o{ GROUPS : parent_child
```

- **Identifiers** are unique among siblings, at the top level, too; always
  address entries by `id`.
- **Assignments** of tags and groups always include the complete ancestor
  chain.
- **More:** [docs/db_er.md](docs/db_er.md) has a rendered diagram
  ([docs/db_er.svg](docs/db_er.svg)), example SQL and notes.

## History

- **Port:** PicDB was ported from Python/Tkinter to Swift/SwiftUI in 2026.
  [docs/swift_migration_assessment.md](docs/swift_migration_assessment.md)
  covers the assessment, the trial results and each phase.
- **Python removal:** [docs/python_retirement.md](docs/python_retirement.md)
  is the parity checklist behind the removal of the Python app.
- **Python code:** `git checkout python-final` brings it back for
  reference.

## License

MIT License, see [LICENSE.txt](LICENSE.txt). Repository:
<https://github.com/stbraun/picdb>. Author: Stefan Braun.
