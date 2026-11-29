# PicDB Swift port

Swift/SwiftUI port of PicDB. It uses the same PostgreSQL schema
(`../scripts/setup_db.sql`), so the Python and Swift apps can run side by side.
The plan and the reasons for it are in
[`../docs/swift_migration_assessment.md`](../docs/swift_migration_assessment.md).

Current state: **phase P0**, the core library without UI, on the
`swift-port` branch. The trial (spike) is on `swift-spike`.

| Target | Purpose |
|---|---|
| `PicDBCore` | Models, configuration (same YAML search path as Python), `Repository` on PostgresNIO with reads, writes and the tag/group hierarchy rules, file helpers (hashing, missing files, import scan), ImageIO image loading |
| `picdb-spike` | Command-line probes: database reads and timings, PSD decoding compared with the Python preview |
| `PicDBListBench` | SwiftUI window for measuring picture-list performance, with SwiftUI `Table` or AppKit `NSTableView` |
| `PicDBCoreTests` | Swift Testing tests: pure rules and files, plus database tests against `pictest` |

Requirements: Xcode 26 / Swift 6, macOS 15 or later.

## Build and test

```bash
make swift-build       # or: cd swift && swift build (-c release for timings)
make swift-test        # runs the tests, then test/cleardb.sql on pictest
```

The database tests create `UT_` fixtures in `pictest` and clear them after
every test. They run serialized; don't run them at the same time as the
Python tests.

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
