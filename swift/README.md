# PicDB Swift port

Swift/SwiftUI port of PicDB. It uses the same PostgreSQL schema
(`../scripts/setup_db.sql`), so the Python and Swift apps can run side by side.
The plan and the reasons for it are in
[`../docs/swift_migration_assessment.md`](../docs/swift_migration_assessment.md).

Current state: the **trial (spike)**, a read-only core plus probes, on the
`swift-spike` branch.

| Target | Purpose |
|---|---|
| `PicDBCore` | Models, configuration (same YAML search path as Python), read-only `Repository` on PostgresNIO, ImageIO image loading |
| `picdb-spike` | Command-line probes: database reads and timings, PSD decoding compared with the Python preview |
| `PicDBListBench` | SwiftUI window for measuring picture-list performance, with SwiftUI `Table` or AppKit `NSTableView` |
| `PicDBCoreTests` | Swift Testing unit tests (no database) |

Requirements: Xcode 26 / Swift 6, macOS 15 or later.

## Build and test

```bash
cd swift
swift build            # debug; add -c release for timings
swift test
```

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
