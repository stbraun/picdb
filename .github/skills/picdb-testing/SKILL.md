---
name: picdb-testing
description: 'Run and write tests for PicDB (Swift Testing). Use when running make test, writing database fixtures, testing the Repository or view models against the pictest database, testing UI in a hosted window, and resetting test database state.'
user-invocable: true
---

# PicDB Testing

## Running
- `make test`: `swift test` in `swift/`, then `test/cleardb.sql` on `pictest`
  (always, even if tests fail).
- One suite: `cd swift && swift test --filter RepositoryTests`, followed by
  `psql -U sb -d pictest -p 5432 -f test/cleardb.sql`.
- Only `pictest` is ever used for tests, probes or benchmarks; never `npix`
  or `mypics`.
- The server wants passwords over TCP (`scram-sha-256`): `swift test`
  connects as `sb` with the password from `~/.pgpass` (libpq's rules,
  `PasswordFile`); `psql` without `-h` uses the socket (`peer`, no
  password). The whole suite also passes as `picdb_app` (row rights
  only), so tests need no DDL.

## Suites
- `PicDBCoreTests`:
  - `HierarchyTests` and `MediaFilesTests`: pure, no database
  - `ConfigurationTests` (with `PasswordFileTests`) and `LoggingTests`
    (also the log's 0600 permissions)
  - `FileNumberingTests`: pure planning of Unify Numbering
  - `RepositoryTests`: database
  - `ContentSearchTests.swift`: filter by content, also with the real models
    and macOS desktop photos if present
  - `FaceRecognitionTests.swift`: face rules, persons in the database (with
    a fake detector), the real detector if the model is installed, and real
    photos with `PICDB_TEST_FACES=folder`
- `PicDBUITests`:
  - tree, filter and selection logic
  - `PicturesModelDatabaseTests`: view models against `pictest`
  - `EntryFormTests`: SwiftUI views in an `NSWindow`; text goes in through
    the field editor's `insertText` (descriptions: the `NSTextView` of
    `DescriptionEditor`, `type(_:intoEditor:)`), and saving is triggered with ⌘S via
    `performKeyEquivalent`

## Fixtures
- Use `TestDatabase` from `swift/Tests/Support`: `db.name("T")` gives
  `UT_<random>_T_<random>`, and `db.clear()` in `deinit` deletes rows with
  this test's prefix.
- Suites run in parallel, so never delete other tests' rows. The global
  `cleardb.sql` (all `UT_` rows) runs only after the whole run.
- Class suites (`final class`) get a fresh instance per test: start the pool
  in `init` (`await repo.startPool()`) and clean up in `deinit`.
- Files: create them in a fresh temporary folder, and name imported files
  with the test prefix so their pictures are cleaned up.

## Hints
- Swift Testing exports its own `Tag`; test files declare
  `typealias Tag = PicDBCore.Tag`.
- Synthetic mouse clicks do not reach SwiftUI controls; use key equivalents
  or call the model.
- Visual checks: `swift/Scripts/seed_demo_pictest.sh`, then
  `PicDB --db pictest --snapshot FILE --snapshot-steps load,select:1`, then
  `make cleardb`.
