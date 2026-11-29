# PicDB Swift port

Swift/SwiftUI port of PicDB. It uses the same PostgreSQL schema
(`../scripts/setup_db.sql`), so the Python and Swift apps can run side by side.
The plan and the reasons for it are in
[`../docs/swift_migration_assessment.md`](../docs/swift_migration_assessment.md).

Current state: **phase P3**: the app is feature-complete for daily use and
can be packaged, on the `swift-port` branch. The Python app stays until it is
retired; see [`../docs/python_retirement.md`](../docs/python_retirement.md).

| Target | Purpose |
|---|---|
| `PicDB` | The macOS app: pictures, groups and tags tabs above a status bar |
| `PicDBUI` | Its SwiftUI views and view models (picture list on `NSTableView`) |
| `PicDBCore` | Models, configuration (same YAML search path as Python), `Repository` on PostgresNIO with reads, writes and the tag/group hierarchy rules, file helpers (hashing, missing files, import scan), ImageIO image loading |
| `picdb-spike` | Command-line probes: database reads and timings, PSD decoding compared with the Python preview |
| `PicDBListBench` | SwiftUI window for measuring picture-list performance, with SwiftUI `Table` or AppKit `NSTableView` |
| `PicDBCoreTests` | Swift Testing tests: pure rules and files, plus database tests against `pictest` |
| `PicDBUITests` | View-model logic: trees, filter criteria, launch options |

Requirements: Xcode 26 / Swift 6, macOS 15 or later.

## Build and test

```bash
make swift-build       # or: cd swift && swift build (-c release for timings)
make swift-test        # runs the tests, then test/cleardb.sql on pictest
```

The database tests create fixtures in `pictest`. Each test uses its own
`UT_<random>_` prefix and deletes only its own rows afterwards
(`Tests/Support`), so suites can run in parallel. `make swift-test` runs
`test/cleardb.sql` at the end. Don't run the Swift tests at the same time as
the Python tests, whose cleanup removes all `UT_` rows.

## Packaging, install and version

```bash
make swift-app        # swift/dist/PicDB.app: release build, ad-hoc signed
make swift-install    # ... and install it as ~/Applications/PicDB.app
                      # (replaces the Python app; `make install` puts it back)
make swift-bump       # 1.2.3 -> 1.2.4; PART=minor|major or VERSION=x.y.z
```

- **Version:** `swift/Config/Version.xcconfig` (`MARKETING_VERSION`,
  `CURRENT_PROJECT_VERSION`) is the single source of the Swift app's
  version. `build_app.sh` writes it into `Info.plist`, and the app reads it
  from there; unpackaged runs show "dev".
- **Bumping:** `make swift-bump` works like `agvtool`. It changes the
  marketing version, raises the build number, commits, and tags
  `swift-vX.Y.Z`. It refuses a dirty working tree. The Python app keeps its
  bumpversion versioning until it is retired.
- **Signing:** ad hoc only, which is enough on this Mac. Distributing to
  other Macs needs a Developer ID certificate and notarization.
- **Which database:** started from Finder, the app uses the configuration
  file. Without `~/.picdb/picdb_app.yaml` that is the bundled default,
  `pictest`. For `npix`, either put `db: {name: npix, ...}` into that file
  (the Python app reads it, too), or start it with
  `open -a PicDB --args --db npix`.

## Maintenance and logging

```bash
make swift-hash-all DB=npix              # hash every picture file and store it
make swift-hash-all DB=npix PATH_PATTERN='%/2024/%'   # only matching paths
make swift-open DB=npix                  # open the installed app on npix
```

- **`picdb-tool hash-all`** replaces `scripts/update_picture_hashes.py`.
  It hashes files in parallel (`--jobs`, default 4), stores the hashes in
  batches, and lists skipped files with the reason.
- **`swift/Scripts/open_picdb.sh [DATABASE]`** replaces
  `scripts/start_npix.sh`.
- **Logging:** the app and `picdb-tool` log to `~/.picdb/picdb_swift.log`
  (10 MB, three backups), and warnings and errors also go to stderr. The
  line format is the Python app's:
  `time label LEVEL file function:line - message`.
  - The app logs its start, imports, deletions and every error shown in an
    alert.
  - Change the defaults in `~/.picdb/picdb_app.yaml`:

    ```yaml
    log:
      file: ~/.picdb/picdb_swift.log
      level: info        # trace, debug, info, notice, warning, error, critical
    ```

## The app

```bash
make swift-run              # database from the configuration (pictest by default)
make swift-run DB=npix      # or: swift run PicDB --db npix [--user U] [--host H] [--port P]
```

The configuration is found as in Python: `./picdb_app.yaml`,
`~/.picdb/picdb_app.yaml`, then the bundled default. The password comes from
there or from `PGPASSWORD`, never from the command line.

What the app covers:

- **Pictures:** a filter on path, description and max. records, plus tag and
  group outlines. Click a row's circle to cycle it through *not used* →
  *required* → *excluded*. Excluding an entry also excludes its subtree.
  - The toolbar has Load (⏎ in a filter field), Find (missing files,
    duplicates, pictures without tags), Import New Pictures…, Delete… and
    Reset (⌘R).
  - The list is an `NSTableView`. You can sort by column; double-click opens
    a picture, and the context menu has Open, Reveal in Finder, Copy Path,
    Recalculate Hash and Delete….
  - **Editor**, for one picture: identifier, path, description, and
    tag/group checkboxes.
  - **Editor**, for several pictures: only the checkboxes. An entry that some
    of the pictures have shows a dash; clicking it assigns it to all of them.
  - Checking an entry also checks its ancestors; unchecking it also unchecks
    its subtree. Save (⌘S) or Revert. Unsaved edits are dropped when the
    selection changes, as in Python.
  - **Delete** removes the records, and optionally moves the files to the
    Trash.
  - **Import** works like Python's *find new pictures*: choose a folder,
    with or without subfolders, up to max. records. Files are hashed in
    parallel with progress, and the imported pictures are listed afterwards.
  - The preview uses ImageIO, with EXIF orientation and color profiles
    applied. MP4 and MOV play inline; for MPG there is a button to open it
    in the default app.
- **Groups / Tags:** an outline with identifier and description, a quick
  search, and a Filter section, as in Python: identifier and description
  as LIKE patterns and max. records; for groups also the tags a group must
  have. There is an editor for identifier and description. You can create new entries at the top level or below the
  selection, and delete them (refused while an entry has children).
  - To move an entry, drag it onto another one, or choose "Move to Top
    Level" from the context menu. Moves ask for confirmation, as in Python.
  - A group's tags are checkboxes that save at once, as in Python.
  - Details show the number of pictures and the first 200 of them.
- **Status bar:** version, database, counts, memory, and a refresh button.

### Demo data and window snapshots

```bash
# from the repository root: UT_ demo records in pictest pointing at real files
swift/Scripts/seed_demo_pictest.sh /System/Library/Desktop\ Pictures/*.heic
# development: PNG of the window after some UI steps, then quit
swift/.build/debug/PicDB --snapshot /tmp/shot.png --snapshot-steps load,select:1
psql -U sb -d pictest -p 5432 -f test/cleardb.sql
```

## Core API at a glance

```swift
let config = try AppConfiguration.load()
try await Repository.withRepository(config.database) { repo in
    let root = try await repo.addTag(NewTag(identifier: "nature"))
    let child = try await repo.addTag(NewTag(identifier: "landscape", parentID: root.id))
    var picture = try await repo.addPicture(NewPicture(identifier: "IMG_1", path: "/p/IMG_1.jpg"))
    picture.tags = [child]
    picture = try await repo.savePicture(picture)   // tags: nature, landscape
    let found = try await repo.pictures(matching: PictureFilter(tagIDs: [root.id]))
}
```

Models: `Tag`, `PictureGroup`, `PictureRecord` (persisted, always with `id`)
and the drafts `NewTag`, `NewGroup`, `NewPicture`. Errors: `PicDBError`.

## Probes

All probes default to the database named in the configuration, which is
`pictest` in the bundled default. Use `pictest` for any testing.

```bash
# Database reads and timings
.build/release/picdb-spike db --limit 500

# PSD previews: decode with ImageIO, render with the Python app, compare
.build/release/picdb-spike psd --out /tmp/psd --python [FILE.psd ...]
```

## Picture-list benchmark

```bash
# from the repository root: seed 20,000 UT_ pictures into pictest
psql -U sb -d pictest -p 5432 -v count=20000 -f swift/Scripts/seed_bench_pictest.sql

swift/.build/release/PicDBListBench --limit 5000            # SwiftUI Table
swift/.build/release/PicDBListBench --limit 5000 --appkit   # NSTableView
# --auto scrolls through all rows, prints timings and quits

# always clean up afterwards
psql -U sb -d pictest -p 5432 -f test/cleardb.sql
```
