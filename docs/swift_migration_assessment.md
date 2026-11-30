# PicDB: Swift migration assessment

*Status: spike (§9), P0–P3 (§10–13) done; retirement gaps closed (§14). Written 2026-11-29 against PicDB 1.12.1.*

## 1. Summary and recommendation

**Recommendation: go, but as an incremental side-by-side port that starts with
a time-boxed spike.** Decide whether to continue after the spike answers two
open questions: PSD preview fidelity, and list performance at the largest
max-records values you actually use.

Why the port is feasible:

- **The database stays the same.** Swift can use the existing PostgreSQL
  schema (`scripts/setup_db.sql`) unchanged, so the Python app and a Swift app
  can run against the same `npix` database at the same time. There is no data
  migration and no big-bang cutover, and the Python app stays usable until the
  Swift app reaches parity.
- **The app is already macOS-only in practice.** It ships as a PyInstaller
  `.app` and uses `open -R` (`picdb/uipictures.py:880`), so nothing is lost
  by moving to an Apple-only stack.
- **Apple frameworks replace hand-written code.** ImageIO/CoreImage handle
  EXIF orientation, ICC color management, HEIC and 16-bit images natively,
  which removes `_apply_color_profile` and the Pillow and LANCZOS workarounds.
- **The domain logic is small and well tested.** About 2.4k lines of
  non-UI code and 99 tests serve as an executable specification.

What makes it expensive:

- **The UI is about 60 % of the code** and cannot be ported line by line. It
  has to be redesigned in SwiftUI.
- **There is no Swift equivalent of `psd-tools`.**
- **Learning Swift, SwiftUI and structured concurrency at the same time** is
  the main schedule risk.

Rough effort: **13–19 person-weeks** of focused work, about 3–5 calendar
months part-time (see §6).

## 2. Current architecture

```
Tkinter / ttk UI  ─ app, uipictures, uimasterdata, uigroups, uitags,
     │              selector, uistatus, uicommon               3,743 lines
     ▼
Services          ─ pictureservices, groupservices, tagservices   591
     │
     ▼
Persistence       ─ persistence (py-postgresql, LRU caches)      1,273
     │
     ▼
PostgreSQL        ─ tags, pictures, groups, picture2tag,
                    picture2group, group2tag

Models            ─ entity, picture, tag, group                    401
Infrastructure    ─ config (YAML), log, cache, commons, version    374
                                                        total   6,382
Tests (pytest, DB-backed against `pictest`)        99 tests,   1,920
```

Notable characteristics:

- **Single synchronous connection.** All DB calls run on the Tk main thread.
  Transactions go through `Persistence.execute_in_transaction`.
- **Hierarchy rules live in Python.** When a picture or group is assigned a
  tag or group, it also gets the full ancestor chain. Removing an assignment
  also removes assigned descendants and ancestors that no other assignment
  still needs. Moving an entity reparents the existing assignments. See
  `_hierarchy_keys_to_remove`, `_reparent_assignments` and `_has_ancestor`
  in `picdb/persistence.py:266-410`.
- **Filtering is built as dynamic SQL.** `LIKE` on path and description,
  `INTERSECT` per selected group or tag, and `NOT EXISTS` with
  `WITH RECURSIVE` subtrees per excluded group or tag
  (`persistence.py:927-1004`).
- **Batch hydration.** `_batch_tags_for_pictures` and the related helpers
  avoid N+1 queries. `retrieve_all_picture_paths()` stays path-only.
- **UI events are custom.** `Observable` (`uicommon.py`) relays the virtual
  events `<<ItemAssigned>>`, `<<ItemUnassigned>>` and others between widgets.

## 3. Module-by-module mapping

Effort: S < 1 week, M 1–3 weeks, L > 3 weeks.

| Python module | Lines | Swift equivalent | Effort | Notes |
|---|---:|---|:-:|---|
| `entity.py`, `tag.py`, `group.py`, `picture.py` | 401 | `struct Tag/Group/Picture: Identifiable, Hashable` with `id: Int?` | S | Equality by DB key, as `Entity.__eq__` does today. A parent reference becomes `parentID` plus lookup in an in-memory tree. This avoids reference cycles. |
| `persistence.py` | 1,273 | `actor Repository` on **PostgresNIO** `PostgresClient` | L (mostly mechanical) | Keep the SQL text nearly verbatim; `$n` placeholders are the same. `unnest($1::int[], $2::int[])` works with Swift `[Int32]` binding. Map SQLSTATE `23505` to `DuplicateError`. Port the hierarchy helpers as pure functions on `[Int: Int?]` and unit-test them without a DB. |
| `cache.py` | 113 | Small generic `LRUCache<Key, Value>` inside the repository actor | S | Keep hit and miss counters for the status bar. `NSCache` has no stats and no deterministic eviction, so it is not a good fit. |
| `pictureservices.py`, `groupservices.py`, `tagservices.py` | 591 | Thin `async` methods or extensions on `Repository` | S–M | `hash_picture` becomes CryptoKit `SHA256` with streamed 1 MiB chunks. The hex digests are identical, so stored hashes stay valid. `delete_file=True` becomes `FileManager.trashItem` (safer than deleting). |
| `config.py`, `resources/config_app.yaml` | 120 | `Codable` config struct, decoded with **Yams** | S | Keep the same search path: `./picdb_app.yaml`, then `~/.picdb/picdb_app.yaml`, then the bundled default. `PGPASSWORD` fallback is unchanged. The Keychain is an optional later improvement. |
| `log.py`, `resources/config_log.yaml` | 47 | `os.Logger` (unified logging) | S | Python-style config files are no longer needed. Use Console.app or `log stream`. The method-trace feature (`trace.*`) is dropped in favor of Instruments. |
| `commons.py`, `_version.py`, `__init__.py` | 94 | `Bundle.main` resources, `CFBundleShortVersionString` | S | |
| `app.py` | 231 | `@main struct PicDBApp: App`, `WindowGroup`, `Commands` for menus | S | Window geometry is restored automatically, so `ui.geometry` is no longer needed. |
| `uicommon.py` (`Observable`) | 90 | Not needed: `@Observable` view models plus SwiftUI bindings | – | This module is the biggest simplification. |
| `uimasterdata.py` (`PicTreeView`, `HierarchicalTreeView`, `FilteredTreeView`) | 699 | Generic `HierarchyList` view built on `List(children:)` or `OutlineGroup`, `.contextMenu`, `.draggable`/`.dropDestination` for reparenting, `.confirmationDialog` | L | Lazy child loading (`_load_children_for_node`) maps to loading children on expand. Drag-and-drop reparenting with confirmation is built in. |
| `uitags.py`, `uigroups.py` | 1,051 | `TagsView`, `GroupsView`: sidebar hierarchy plus a `Form`-based editor | M | Both share most code through the generic hierarchy view. |
| `selector.py` (two-pane assign/exclude) | 345 | `AssignmentPicker`: available, assigned and excluded lists with add/remove buttons | M | This is a good candidate for a UX redesign, for example token fields or checkable outlines, rather than a literal port. |
| `uipictures.py` | 1,157 | `PicturesView`: filter sidebar, `Table` (or `NSTableView`), `Inspector`, preview | L | Draggable grid separators map to `HSplitView`/`VSplitView`. Mass-assignment editing stays. Import (`find_new_pictures`) uses `NSOpenPanel` plus a recursion toggle, and runs hashing in a `TaskGroup` with progress. |
| Image preview (`_open_image_for_display`, `_apply_color_profile`) | ~45 | `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceCreateThumbnailWithTransform`; full view via `NSImage`/`Image` | S | Orientation, ICC and 16-bit are handled by the OS. The `not_found.png` and `not_supported.png` placeholders are kept. |
| Video (`.mp4`, `.mpg`, `.mov`) | – | AVKit `VideoPlayer`; thumbnails via `AVAssetImageGenerator` | S | This adds inline video playback, which the current UI cannot do. `.mpg` (MPEG-1/2) is not supported by AVFoundation, so it falls back to an external viewer. |
| Open in viewer or reveal in Finder | – | `NSWorkspace.shared.open(_:)`, `activateFileViewerSelecting(_:)` | S | |
| `uistatus.py` (psutil memory, counts, cache stats) | 170 | Status bar view; memory via `task_info`/`phys_footprint` | S | |
| Tests (`test/`) | 1,920 | Swift Testing (`@Test`) in the `PicDBCore` package against `pictest` | M | See §4.4. |
| Packaging (`PicDB.spec`, `Makefile build/install`, bumpversion) | – | Xcode project or SPM plus `xcodebuild`, Developer ID signing and notarization | S–M | Version comes from an `.xcconfig` (`MARKETING_VERSION`). The Makefile targets become thin wrappers around `xcodebuild`. |

### Dependencies after migration

| Today (Python) | Swift |
|---|---|
| py-postgresql | [PostgresNIO](https://github.com/vapor/postgres-nio): `PostgresClient` with a built-in connection pool, async/await, actively maintained by Vapor |
| Pillow, psd-tools | ImageIO, CoreImage, QuickLookThumbnailing (system) |
| PyYAML | [Yams](https://github.com/jpsim/Yams) |
| psutil | Darwin `task_info` (system) |
| hashlib | CryptoKit (system) |
| tkinter | SwiftUI plus selective AppKit |
| pytest, hypothesis | Swift Testing (`swift-testing`); property tests are hand-rolled or use a small generator |

That leaves two third-party packages, down from five runtime dependencies.

## 4. Risks and open issues

### 4.1 PSD/PSB fidelity (high → resolved by the spike, §9.2)

`psd-tools` *renders* a composite from the layers, including for 16-bit
files. ImageIO, and therefore Finder and Quick Look, only reads the
**embedded flattened composite** that Photoshop writes when the file is saved
with *Maximize Compatibility*. Without it, the embedded image is a placeholder
("This layered Photoshop file was not saved with a composite image"). Users
also report that Quick Look fails for files with more than about 21 alpha
channels, and for very large PSBs.

**Spike task:** run a sample of real PSD/PSB files from the `npix`
collection through `CGImageSourceCreateImageAtIndex` and compare the result
with `psd-tools`.

If the results differ, the fallbacks are:

1. Accept the limitation and show the "not supported" placeholder. Document
   that Maximize Compatibility is required.
2. Ship a small bundled CLI helper that keeps `psd-tools`, call it through
   `Process`, and cache the rendered previews.
3. Use QuickLook's `QLThumbnailGenerator`. This has the same composite
   limitation, but it is better at very large files.

### 4.2 Picture list performance (low → decided by the spike: `NSTableView`, §9.3)

The picture list is always capped by the filter pane's max-records value
(default 500, `FilteredTreeView.limit_default` in `picdb/uimasterdata.py:577`).
The `cache.pictures: 50000` setting only sizes the in-memory LRU cache in the
persistence layer and never reaches the UI.

Developers report that SwiftUI `Table` and `List` on macOS slow down at row
counts in the thousands. The results vary by OS release, and there was a
regression in macOS 15.5. At the default of 500 rows this should not matter.
It could only matter if the limit is raised a lot.

**Mitigation:** keep the max-records cap, use stable `Int` identifiers, and
keep row views cheap. In the spike, benchmark at the default limit and at the
highest limit you actually use. Fall back to `NSTableView` (wrapped in
`NSViewControllerRepresentable`) only if that benchmark fails.

### 4.3 Hierarchy semantics (medium)

The rules for assigning, unassigning and reparenting are subtle: ancestor
chains, shared ancestors, and descendant removal. A port that gets them
slightly wrong would silently corrupt assignments in the shared production
database.

**Mitigation:** port the helpers as pure functions first. Port the
corresponding tests one to one: `test_move_tag_updates_picture_and_group_assignments`,
`test_remove_picture_from_group_keeps_shared_ancestor`,
`test_move_tag_below_own_descendant_is_refused` and others. During the
side-by-side phase, run both test suites against `pictest`.

### 4.4 Test database hygiene (low)

The Swift tests must follow the same conventions as the Python tests: create
only `UT_*` fixtures, and always run `psql -U sb -d pictest -p 5432 -f
test/cleardb.sql` afterwards, even when tests fail. Add a `make swift-test`
target that mirrors the existing `make test` structure.

### 4.5 Concurrent writers during coexistence (low)

Two apps with separate in-memory LRU caches can show stale data after the
other app writes. The current app already lives with this, because the caches
are per process. Use the Swift app read-only until P2, and give it a refresh
command.

### 4.6 Learning curve (medium)

SwiftUI state ownership, actors and `Sendable` checking (Swift 6 strict
concurrency) slow down the first weeks noticeably. Porting the core first (P0),
where Swift is closest to Python, eases this.

### 4.7 Fixes to make while porting

- `retrieve_filtered_pictures` and other places build SQL with
  `str.format` for integer keys and the `LIMIT` value. The values are integers,
  so this is safe today, but the Swift version should bind them as parameters
  (for example `= ANY($3::int[])`).
- *Resolved:* `UNIQUE (identifier, parent)` did not stop duplicate *root*
  identifiers, because PostgreSQL treats NULLs as distinct. The schema now
  uses `UNIQUE NULLS NOT DISTINCT` (PostgreSQL 15+, running on 17).
  Existing databases are migrated with
  `scripts/migrate_unique_nulls_not_distinct.sql`. The Swift port can rely on
  identifiers being unique among siblings, including at the root, and should
  map a unique violation on insert or rename to a duplicate error, as the
  Python code does.

## 5. Gains by motivation

**Native macOS UI**
- Standard sidebar, toolbar, inspector, menus and keyboard shortcuts.
- Dark mode, accessibility and drag-and-drop with Finder, for example
  dragging files in to import them.
- Inline video playback and Quick Look (space bar).

**Performance**
- Image decoding and thumbnailing run in ImageIO (hardware-accelerated where
  available) instead of Pillow plus Tk `PhotoImage` conversion.
- Import hashing and thumbnail generation run concurrently in a `TaskGroup`
  with progress, instead of blocking the UI thread.
- A pooled async DB client keeps the UI responsive during long queries. The
  SQL itself, and therefore the DB-side cost, does not change, so filtering
  is not expected to get faster.

**Maintainability and learning**
- Static types catch the entity, key and optional mix-ups that are runtime
  errors today.
- One signed and notarized `.app` without PyInstaller's bundled interpreter.
  Startup and app size improve.
- Two third-party dependencies instead of five.

## 6. Effort estimate

The estimate assumes one developer who is experienced with this code base and
new to SwiftUI. Weeks are focused full-time equivalents.

| Phase | Scope | Weeks |
|---|---|---:|
| Spike (go/no-go) | PostgresNIO connection, read pictures and tags, PSD test (§4.1), picture-list benchmark at realistic max-records values (§4.2) | 1 |
| P0 Core | `PicDBCore` SPM package: models, repository, services, config, LRU cache, ported DB tests | 3–4 |
| P1 Read-only browser | App shell, tags, groups and pictures views, filters (include and exclude), preview, video, status bar | 3–5 |
| P2 Editing | Editors, assignment picker, mass assignment, reparenting by drag-and-drop, delete, import (`find_new_pictures`), hash recalculation | 4–6 |
| P3 Tools and release | Missing-file, duplicate and untagged tools; signing, notarization, Makefile, versioning; docs; retiring the Python app | 2–3 |
| **Total** | | **13–19** |

## 7. Proposed roadmap (if go)

1. **Spike** in a throwaway branch. Exit criteria: PSD results are acceptable
   (or a fallback is chosen), and the picture list scrolls smoothly at the
   highest max-records value you use, with either `Table` or `NSTableView`.
2. **P0: `PicDBCore`.** Port `test_persistence.py`, `test_group.py`,
   `test_picture.py`, `test_cache.py` and `test_db_parameters.py` first, then
   implement until they pass against `pictest`. Pure hierarchy functions get
   DB-free unit tests.
3. **P1: read-only app** used daily next to the Python app, against `npix`.
4. **P2: editing.** Once the Swift app writes, run both test suites before
   each release.
5. **P3: parity checklist** against the Python feature list in `README.md`.
   Then freeze the Python app and archive it to a branch.

Suggested repository layout: either keep Swift in the same repository under
`swift/` (`Package.swift`, `Sources/PicDBCore`, `Sources/PicDBApp`,
`Tests/PicDBCoreTests`), so that `scripts/` and `test/cleardb.sql` stay
shared, or move it to a new repository when the Python app is retired.

## 8. Alternatives considered

- **Keep Python, replace Tkinter with PySide6/Qt.** Much smaller effort,
  roughly the UI share only. It improves the look and list performance, but
  it is not truly native, keeps PyInstaller, and does not meet the Swift
  learning goal.
- **SwiftUI front end over the existing Python core** (via a local HTTP or
  XPC bridge). This rewrites the UI anyway and adds a permanent glue layer
  and two runtimes. Rejected.
- **Move to SQLite or SwiftData at the same time.** Rejected for now: it
  would require a data migration, break the shared-database coexistence, and
  make the existing SQL scripts obsolete. It can be revisited after P3.

## 9. Spike results (2026-11-29)

Code: `swift/` (package `PicDB`: `PicDBCore`, `picdb-spike`,
`PicDBListBench`), branch `swift-spike`. Machine: Intel iMac, macOS 26.7,
Swift 6.3.3, PostgreSQL 17.12. Release builds.

### 9.1 Database access (PostgresNIO 1.33)

The connection works with the existing configuration and trust
authentication. The SQL from `persistence.py` was ported nearly verbatim,
with all values bound as parameters. The Swift reads return **the same 500
pictures, tags and order** as `retrieve_filtered_pictures('%', '%', 500, [], [])`,
checked with an order-sensitive fingerprint.

| Read (65k pictures, 290 tags, 521 groups) | Python | Swift |
|---|---:|---:|
| `retrieve_all_picture_paths()` | 176 ms | 73 ms |
| Filtered pictures, limit 500, with batch tag hydration | 133 ms | 11 ms |

Lessons for P0:
- Python's `Picture` sorts by **path in code-point order** (`Picture.__lt__`),
  not by identifier, and not in the database collation's order. Swift's
  `String <` normalizes Unicode, so the port compares `unicodeScalars`.
  A unit test covers this.
- SwiftUI exports its own `Group` and `Picture`-like types, so the model
  names clash in UI code. P0 should pick clash-free names, for example
  `PictureGroup`, or qualify them as `PicDBCore.Group`.
- Persisted models carry a non-optional `id`. Unsaved entities will get
  separate draft types instead of an optional `id`.

### 9.2 PSD previews

All **87 PSD files** referenced in the picture collection (there are no PSB
files) were decoded by ImageIO and compared with the Python app's preview code
(`_open_image_for_display`: psd-tools composite plus ICC conversion).

- **87 of 87 SAME:** identical size, mean RGB difference ≤ 0.8/255, and no
  pixels differing by more than 24/255.
- **ImageIO is usually much faster:** 2–10 times faster on all but the
  smallest files (for example 2.7 s compared with 15.7 s at 21 MP). On the
  two smallest files (≤ 0.5 MP) Python was slightly faster: 0.04–0.13 s
  compared with 0.10–0.16 s. These times are for full-resolution decoding.

All files in this collection contain the composite image. No fallback is
needed. Files saved without *Maximize Compatibility* would still show
Photoshop's placeholder image, so the "not supported" handling stays.

### 9.3 Picture list

Synthetic `UT_` data was seeded into `pictest` (`swift/Scripts/seed_bench_pictest.sql`).
The test jumps 25 rows every 16 ms. That is a worst case, because each step
brings a fresh screen of rows. The values below are the main-thread time per
step (p50 / p95 / max) and the time to display after loading.

| Rows | SwiftUI `Table` | `NSTableView` |
|---:|---|---|
| 500 (default limit) | 48 / 57 / 57 ms, display 161 ms | 31 / 38 / 38 ms, display 66 ms |
| 5,000 | 52 / 55 / 64 ms, display 203 ms | 33 / 45 / 324 ms*, display 63 ms |
| 20,000 | 68 / 77 / 106 ms, display 446 ms | 29 / 34 / 47 ms, display 57 ms |

\* a single outlier; p95 is unaffected.

SwiftUI `Table` costs 2–3 times more per step, gets slower as rows increase,
and logs an AppKit warning ("reentrant operation in its NSTableView
delegate"). `NSTableView` stays flat. **Decision: use `NSTableView`, wrapped
in `NSViewRepresentable`, for the picture list.** The wrapper is about 100
lines and already exists in `PicDBListBench`. Use SwiftUI for everything
else, including the tag and group lists, which are much smaller.

### 9.4 Verdict

**Go.** Both open risks are resolved, and the database layer is already
faster than Python. The next step is P0: `PicDBCore` with writes,
hierarchy maintenance, caches, and the ported DB tests against `pictest`.

## 10. P0 progress (2026-11-29)

`PicDBCore` now covers the persistence and service layers: tags, groups and
pictures with all reads and writes, the hierarchy rules, the picture filter
(include all / exclude subtrees), and the file helpers (SHA-256, missing
files, import scan). There are 70 tests: 26 need no database, and 44 port
`test_persistence.py` and `test_picture_filters.py` to run against `pictest`.
`make swift-test` runs them with the usual cleanup.

Deliberate differences from the plan and from Python:

- **No entity caches.** Models are values, and reads are 5–12 times faster
  than in Python, so the LRU caches (and their invalidation) were not ported.
  Revisit with the thumbnail cache in P1. The tests that checked cache
  invalidation in Python now check that reads after writes are fresh.
- **Names:** `PictureGroup` and `PictureRecord`, because SwiftUI exports
  `Group` and AppKit imports QuickDraw's `Picture`. Persisted models always
  have an `id`; unsaved ones are draft types.
- **Atomic writes:** each operation, including a whole ancestor chain, runs
  in one transaction. Python commits row by row.
- **Saving tags syncs to the selection.** `savePicture`, `setTags(forGroup:)`
  and `setGroups(forPicture:)` set the assignments to exactly the selected
  entries plus their ancestors. Python used to diff the old and new lists,
  then apply the removal rule to each removed tag. That also dropped a
  selected parent when only its child was deselected. This was reproduced on
  `pictest`: selecting only A after A plus child C left *no* tags. The same
  logic was in `save_group` and the picture editor's group handling.
  *Fixed in Python on 2026-11-29* (`c7b1669` on `master`): the Python app now
  syncs to the selection the same way.
- **Deleting a tag with children** fails with `PicDBError.hasChildren`, as it
  does for groups, instead of a raw foreign-key error.
- **Deleting a picture's file** moves it to the Trash instead of removing it.
- **Ordering:** lists are always deterministic. Picture lists are sorted by
  path in code-point order, and tags and groups by id.

## 11. P1 progress (2026-11-29)

The `PicDB` app is a read-only browser with the three tabs of the Python app
and the status bar (details in `README.md`). Window snapshots on demo
data in `pictest` confirmed the following:

- The filter, list and details work. The preview handles HEIC, EXIF-rotated
  JPEG and missing files, and video plays inline.
- The group and tag outlines show details and their pictures.
- The status bar shows the counts.

There are 81 tests: 10 new ones cover the view-model logic, and two cover the
new count queries.

Notes:

- **SwiftUI `VideoPlayer` crashes** in an SPM executable unless AVKit is
  linked explicitly. `PicDBUI` now links it.
- **Swift Testing exports `Tag`**, which clashes with the model in test files.
  A file-level `typealias Tag = PicDBCore.Tag` solves it.
- **No cache statistics** in the status bar, since there are no entity
  caches (§10). Memory is the physical footprint, as in Activity Monitor.
- **Not yet in P1:** thumbnails in the list (since added: a thumbnail
  view from `QLThumbnailGenerator` with an in-memory cache), and a cache
  for previews.
  Previews load on demand at view size; that is fast enough on demo data
  but still needs a check on the real collection.

## 12. P2 progress (2026-11-29)

The app now edits pictures, tags and groups. Feature list in
`README.md`.

- **Picture editor:** for one picture, the fields and the tag/group
  checkboxes. For several pictures, mass assignment, where partly assigned
  entries show as mixed.
- **Tags and groups:** create, edit, delete, and move by drag and drop with
  a confirmation.
- **Pictures:** delete (optionally moving the files to the Trash), import
  of new media with parallel hashing, and hash recalculation.

Core additions:

- `changeTags/changeGroups(forPictures:adding:removing:)` and
  `changeTags(forGroup:…)` change many owners in one transaction. Added
  entries bring their ancestors; removed entries take their subtree; every
  other assignment stays. This is Python's `change_groups_for_picture` rule,
  now used for every editor.
- The UI's `AssignmentSelection` computes the same result as
  `Hierarchy.changed`, and a test checks that they agree. So the checkboxes
  show exactly what saving will store.
- `importNewMedia` (bounded parallel hashing with progress),
  `recalculateHash`, and the batch reads `pictures(ids:)` and
  `groupIDs(forPictures:)`.

Tests: 97 in total. New ones cover mass assignment, hashing and import in
the core, and the selection model. Another 6 drive `PicturesModel` against
`pictest`: save, mass assignment, a duplicate path, delete, hash and import.

- **Test isolation:** running the UI model tests in parallel with the
  repository tests showed that a global `cleardb.sql` after each test
  deletes the other suite's fixtures. Fixtures now use a per-test prefix and
  each test cleans up only its own rows (`Tests/Support`).
- **Untested:** drag and drop, and the create, move and delete buttons of
  the tag and group tabs. They call repository methods that have tests, but
  synthetic mouse input does not reach the window, so the view glue has
  only been checked by building it. Try it by hand.

## 13. P3 progress (2026-11-29)

Decisions:

- **Signing:** ad hoc and local. There is no Developer ID certificate on
  this Mac, and the Python app was not signed either.
- **Versioning:** xcconfig instead of bumpversion for the Swift app.
- **Python app:** prepared for retirement, not removed.
- **Install:** the Swift app replaces `~/Applications/PicDB.app`.

Done:

- **Packaging:** `make swift-app` builds `swift/dist/PicDB.app` with the
  following:
  - `Info.plist` from `swift/Packaging/Info.plist`, versioned from
    `swift/Config/Version.xcconfig`
  - icon (`resrc/Icon.icns`) and default configuration in
    `Contents/Resources`
  - an ad-hoc signature that passes `codesign --verify --strict`

  `make swift-install` copies the app to `~/Applications`. The packaged app
  was started and showed its bundle version.
- **Config lookup:** the default configuration comes from the app bundle
  first. SwiftPM's resource bundle would have to sit at the top level of
  the `.app`, which code signing rejects.
- **Versioning:** `agvtool` needs an Xcode project, and this is a plain
  Swift package. So `swift/Scripts/bump_version.sh` (`make swift-bump`) does
  the same on the xcconfig file: new marketing version, next build number,
  commit, tag `swift-vX.Y.Z`. It was tested in a throwaway clone. The Swift
  version file is no longer in `.bumpversion.cfg`.
- **Tools:** the missing, duplicate and untagged listings were already in
  place since P1. The picture list now has a Hash column, so duplicates sort
  together.
- **Retirement:** `docs/python_retirement.md` holds the parity checklist and
  the removal plan. The remaining gaps are the following:
  - tag and group filters (pattern, description, limit, tags)
  - a log file
  - a Swift replacement for `update_picture_hashes.py`
  - a replacement for `start_npix.sh`
  - a manual check of drag and drop and of create, move and delete

## 14. Retirement gaps closed (2026-11-29)

All ❌ items of `docs/python_retirement.md` are done:

- **Tag and group filters:** identifier and description patterns and max.
  records, plus the tags a group must have. They run as database queries
  through a small testable `EntryFilter`.
- **Log file:** `~/.picdb/picdb_swift.log` with rotation, using Python's
  line format and local time.
- **`picdb-tool hash-all`:** replaces the Python hash script.
- **`open_picdb.sh`:** replaces `start_npix.sh`.

There are 108 Swift tests now. The new ones cover the log file and handler,
the configuration's `log:` section, the tag limit, rehashing, and the
filter model. Not automated: drag and drop and the create/move/delete
buttons of the tags and groups tabs.

## Sources

- PostgresNIO: <https://github.com/vapor/postgres-nio>, API docs <https://api.vapor.codes/postgresnio/>
- Image I/O basics (Apple): <https://developer.apple.com/library/archive/documentation/GraphicsImaging/Conceptual/ImageIOGuide/imageio_basics/ikpg_basics.html>
- PSD composite and Maximize Compatibility (Library of Congress format description): <https://loc.gov/preservation/digital/formats/fdd/fdd000523.shtml>
- Quick Look PSD alpha-channel limitation: <https://developer.apple.com/forums/thread/755759>
- SwiftUI `Table` performance reports: <https://developer.apple.com/forums/thread/765653>, <https://developer.apple.com/forums/thread/784845>
- NSTableView with SwiftUI: <https://mjtsai.com/blog/2024/04/15/nstableview-with-swiftui>
