---
name: picdb-persistence
description: 'Database persistence guidelines for PicDB (Swift, PostgresNIO). Use when changing Repository queries, the database schema or migrations, adding bulk retrieval methods, avoiding N+1 queries, handling transactions and PicDBError, comparing entities, or maintaining tag/group assignments and hierarchies.'
user-invocable: true
---

# PicDB Persistence

## When to Use
- Changing `swift/Sources/PicDBCore/Repository*.swift`, `Assignments.swift`
  or `Hierarchy.swift`.
- Changing the schema (`scripts/setup_db.sql`) or writing a migration.

## Structure
- `Repository` (a `Sendable` struct over `PostgresClient`) has extensions per
  entity: `Repository+Tags`, `+Groups`, `+Pictures`, `+Persons`, `+Content`; `Repository+Scan`
  analyzes many files; import, rehash and hash
  verification (`verifyPictureHashes`, read-only) are in `MediaImport.swift`;
  file and picture sizes (`measurePictures`, `properties(ofPicture:)`,
  table `picture_properties`) in `Repository+Properties` with the measuring
  in `PictureMeasuring.swift` (`MediaFiles.forEach` runs any per-file work
  in parallel); text in pictures (`recognizeText`, `text(ofPicture:)`,
  table `picture_text`) in `Repository+Text` on `Repository+Scan`;
  renaming files to unify their numbering in `Repository+Numbering`
  (`numberingPlan`, `applyNumbering`), planned by the pure
  `FileNumbering`; new paths for moved or converted files in
  `Repository+Paths` (`pathChangePlan`, `changePaths`), planned by the pure
  `PathRewriting`.
- Start the pool with `startPool()` (or use `Repository.withRepository`)
  before the first query; it returns once the pool task is running.
- Reads use `read { db in ... }`, writes `transaction { db in ... }`: one
  transaction per operation. `transaction` unwraps PostgresNIO's error and
  maps unique violations (23505) to `PicDBError.duplicate`, and foreign-key
  violations (23503) to `.unknownEntity`.

## Rules
- The app connects as `picdb_app` (`scripts/create_app_role.sql`): it may
  only read and write rows (also `LOCK TABLE tag_flags`, which needs
  UPDATE). No DDL, TRUNCATE or superuser functions in app code; schema
  changes run as the owner. Tables the owner creates get the rights by
  default privileges; tables made by another role need the script again.
- `applyNumbering` updates path and identifier in one transaction and
  renames the files inside it (`moveItem` never overwrites); on failure the
  renamed files get their old names back.
- `changePaths` updates only records: path where it is still the old one
  (else nothing changes), identifier only where it is still the old one,
  hash where the change carries one (undo after recalculating).
- Bind every value through `PostgresQuery` interpolation. Only fixed names
  from the closed enums (`Table`, `HierarchyTable`, `Assignment`) go in with
  `\(unescaped:)`.
- Identity is the `id`. `identifier` is unique only among siblings (also at
  the top level: `UNIQUE NULLS NOT DISTINCT`). Models use value equality
  over all fields, so SwiftUI sees edits; compare ids for "same entry".
- Assignments imply the full ancestor chain:
  - add: `assign` (chain from the parent map)
  - remove: `unassign` (subtree plus unused ancestors, `Hierarchy.keysToRemove`)
  - editor save: `sync` (selection plus ancestors)
  - mass assignment: `change` (`Hierarchy.changed`)
  - moving an entry: `applyReparent` inside the same transaction as the
    parent update
- Keep `Hierarchy` functions pure and test them without a database.
- No N+1: hydrate tags and person names with `withTags`; use `pictures(ids:)` and
  `groupIDs(forPictures:)` for batches.
- Faces (`Repository+Persons`): `saveFaces` replaces a picture's faces and
  carries names, rejections and not-relevant marks over; embeddings are
  little-endian floats in `bytea`. Naming a face deletes its rejection for
  that person and its not-relevant mark. `setFaceIgnored` marks a face as
  not relevant (`ignored_faces`) and removes its name; such faces are not
  suggested by `matches` and not counted in `unnamedFaces`. Change
  `FaceRecognition.modelID` when detection or the model changes.
- Databases without the person tables must keep working: reads for lists
  and the editor return no names, the others explain the missing tables
  (`withPersonTables`).
- A failed query ends a transaction: ask `hasAliases(on:)` before using
  `person_aliases` and `hasIgnoredFaces(on:)` before `ignored_faces`,
  which older databases lack.
- Flags (`Repository+Flags`): at most `TagFlag.limit` (5) rows in
  `tag_flags`; `setFlag` locks the table, counts and refuses a sixth
  (`PicDBError.flags`). Without the table, reads return no flags.
  Picture flags come from the loaded tags (ancestors included); groups use
  `flaggedTagsOfGroups()`.
- `picture_text` is optional: `hasPictureText(on:)` before writing; reads
  return nil without it; `query(_:matching:)` names it only when the
  filter has text words (else a stand-in subquery).
- `picture_properties` is optional, too: ask `hasPictureProperties(on:)`
  before writing; reads return nil without it. Width and height are as
  displayed (EXIF orientation, video transform) and NULL when unreadable;
  PostgresNIO cannot bind arrays with NULLs, so batches send 0 and use
  `NULLIF`.
- The filter's kind of file is part of `Repository.query(_:matching:)`, so
  every filtered load (also by content) honours it.
- Picture loads also fill `personIDs` and `unnamedFaces` (faces without a
  person, apart from those marked as not relevant) next to `personNames`.
- `FaceRecognition.similarity` and `References` (matching) use Accelerate;
  keep comparisons there, a Swift loop is very slow in debug builds.
- `allPicturePaths()` stays path-only (import discovery).
- `importNewMedia(tagID:)` assigns the import tag (Settings, stored per
  database by `AppSettings.importTagID(for:)`) with `changeTags`; a tag
  that no longer exists sets `ImportReport.tagMissing`.
- `tags(matching:withoutPictures:)` and `groups(matching:withoutPictures:)`
  find entries without pictures with `NOT EXISTS` on the assignment table;
  ancestors are assigned too, so no entry below them has pictures either.
- `pictureCountsByTag()`/`pictureCountsByGroup()`: one `GROUP BY` over the
  assignment table (about 50 ms for 1.2 million rows); never per row.
- Lists of pictures are sorted by path in code-point order (`sortedByPath`).
- There are no entity caches; reads after writes are always fresh. The one
  exception is `AppModel.tagPictureCounts`/`groupPictureCounts`: reload
  them (`reloadPictureCounts()`, also run by `reloadCounts()` and
  `reloadMasterData()`) after changing picture assignments.

## Schema changes
- Update `scripts/setup_db.sql` and add an idempotent
  `scripts/migrate_<topic>.sql`. It runs in one transaction, refuses unsafe
  data with a clear message, and can be re-run.
- Apply it to `pictest` first, run `make test`, then the other databases.
