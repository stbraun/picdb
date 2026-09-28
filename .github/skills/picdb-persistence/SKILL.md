---
name: picdb-persistence
description: 'Database persistence layer guidelines for PicDB. Use when modifying SQL queries in persistence.py, changing the database schema or writing migrations, adding bulk retrieval methods, avoiding N+1 queries, managing LRU caches, handling transactions and database errors, comparing entities, or maintaining image/tag/group relations and hierarchies.'
user-invocable: true
---

# PicDB Persistence & Query Optimization

## When to Use
- Adding or modifying queries in `picdb/persistence.py`.
- Changing the schema (`scripts/setup_db.sql`) or writing a migration.
- Working with entity models (`Picture`, `Group`, `Tag`) and their relationship tables.
- Optimizing data loading performance for large collections (10k–50k+ items).

## 1. Object Identity and Equality

- Address persisted objects and relationship rows by their numeric database `id`/model `key`.
- Treat `identifier` as a user-facing label or search value only. It is unique
  only among siblings (`UNIQUE (identifier, parent)`), so two tags or groups
  may share a name under different parents.
- `Entity.__eq__`/`__hash__` compare type and `key`; unsaved entities
  (`key is None`) are only equal to themselves. `Picture` compares by `path`
  (unique in the schema). Never reintroduce name-based equality, and never
  compute set differences or `in` checks over identifiers.
- Use `retrieve_*_by_key()` for refreshes, mutations, and relationship
  operations. Name-based retrieval is appropriate only for explicit search
  input, and must not silently select one object when several match.
- Single-row lookups (`retrieve_*_by_key`, `retrieve_picture_by_path`,
  `retrieve_tag_by_name`) return `None` when nothing matches. Query results
  are lists, so test `if not result:`, never `if result is None:`.

## 2. Transactions and Errors

- `execute_sql()` runs one statement in its own transaction.
  `execute_in_transaction([(stmt, args), ...])` runs several statements
  atomically. Any operation with more than one write statement (deletes that
  clear join tables, updates with follow-up assignment changes) must use
  `execute_in_transaction()` so a failure cannot leave partial changes.
- On error both roll back and re-raise. The persistence layer must never
  import Tk or show dialogs; the UI reports errors through
  `report_callback_exception` in `picdb/app.py`.
- `add_*` methods translate `UniqueError` into `DuplicateException`.
- Check preconditions before writing and raise a specific exception:
  `delete_group` raises `HasChildrenException` for groups with children;
  parent changes raise `HierarchyException` if they would create a cycle.

## 3. SQL Construction

- Pass all user-supplied values as `$n` parameters. Only integer keys (cast
  with `int()` or coming from the database) and the integer record limit may
  be formatted into SQL text.
- Bulk writes pass Python lists as arrays, e.g.
  `INSERT ... SELECT * FROM unnest($1::int[], $2::int[]) ON CONFLICT DO NOTHING`.
- Nullable text columns used with `LIKE` filters must be wrapped in
  `COALESCE(col, '')`; otherwise rows with NULL never match, not even `'%'`.

## 4. Preventing N+1 Queries

When fetching multiple entities, never hydrate child relations (tags for
pictures, pictures/tags for groups) in a per-row loop:

- `_batch_tags_for_pictures(picture_ids)`: one `... WHERE p2t.picture IN (...)` join query.
- `_batch_tags_for_groups(group_ids)`: one `... WHERE g2t.group IN (...)` query.
- `_batch_pictures_for_groups(group_ids)`: one `... WHERE p2g.group IN (...)` query.

Pass pre-fetched batches directly into `_create_picture(..., tags=tags)` or
`_create_group(..., pictures=pics, tags=tags)`.

## 5. Cache Synchronization

- `_PICTURE_CACHE`, `_GROUP_CACHE`, `_TAG_CACHE` (`picdb/cache.py` LRUCache
  instances). A configured size of zero or less means unlimited.
- When mutating or deleting records, remove the entry from its cache, and also
  evict every *other* cached entity whose relation lists changed:
  - `add_tag_to_picture`/`remove_tag_from_picture`: the picture.
  - `add_picture_to_group`/`remove_picture_from_group`: every affected group
    key (the group and its ancestors or descendants).
  - `add_tag_to_group`/`remove_tag_from_group`: the group.
  - `delete_picture`: the picture and every group it belonged to (use
    `DELETE ... RETURNING "group"`).
  - `update_tag` with a parent change: the tag, the affected pictures and
    groups. `update_group` with a parent change: the group and all old and
    new ancestors.
- Skipping an eviction leaves stale tags/pictures on cached entities even
  though the join tables are correct.
- Call `.clear()` on caches when the persistence connection is reset or reinitialized.

## 6. Tag and Group Assignment Rules

- A tag assigned to a picture implies its complete parent chain. Persist the
  selected tag and every ancestor through the root in `picture2tag`.
- Treat ancestor links as implicit selector context. When saving a picture,
  expand its desired tag set with all ancestors before calculating additions
  and removals. Otherwise a later save can delete the implicit parent links.
- Tag assignment must be idempotent: do not create duplicate `picture2tag`
  rows when a parent is already linked directly or through another child tag.
- Removing an explicit leaf tag removes its hierarchy-only ancestors only up
  to the first ancestor that still has another assigned sibling branch.
  Removing an ancestor tag removes its selected descendant subtree.
- Assigning a picture to a group implies its complete ancestor chain. Persist
  the selected group and every ancestor through the root in `picture2group`.
- Removing a picture from a group also removes it from that group's complete
  descendant subtree. Remove ancestor memberships only while no remaining
  assigned group has that ancestor in its parent chain.
- Tags assigned to a group follow the same hierarchy rules as tags assigned
  to a picture: persist every ancestor in `group2tag`, preserve implicit
  ancestors across later saves, and remove hierarchy-only ancestors only when
  no sibling branch still requires them.
- Changing a parent (drag and drop, unlink, editor) goes through
  `update_tag`/`update_group`, which call `_reparent_assignments()` for each
  affected join table (`picture2tag` and `group2tag` for tags,
  `picture2group` for groups) and execute the result in the same transaction
  as the `UPDATE`: owners gain the new ancestors, and old ancestors are
  removed unless another assignment still requires them. Never change a
  `parent` column with a separate SQL path.

## 7. Database Schema

- `pictures (id, identifier, path, description, hash)`: `path` is unique;
  `hash` is SHA-256 for duplicate detection; `description` may be NULL.
- `tags (id, identifier, description, parent)` and
  `groups (id, identifier, description, parent)`: `UNIQUE (identifier, parent)`;
  `parent` references the same table and blocks deleting a parent with children.
- Join tables `picture2tag (picture, tag)`, `picture2group (picture, "group")`,
  `group2tag ("group", tag)` reference both sides with `ON DELETE CASCADE`.
  Persistence still deletes join rows explicitly, so the code also works on
  databases that are not migrated yet.
- Schema changes: update `scripts/setup_db.sql` for new databases *and* add
  an idempotent, transactional `scripts/migrate_*.sql` for existing ones
  (see `migrate_join_table_fks.sql`). Data repairs follow the same pattern
  (see `repair_ancestor_links.sql`). Apply migrations to `pictest` first,
  and back up `npix` (`pg_dump -Fc`) before running anything against it.

## 8. Filesystem Discovery

- Use `retrieve_all_picture_paths()` when comparing a filesystem scan with
  registered pictures. It must return only the path set and avoid hydrating
  picture objects or tags.
- Filesystem discovery is performed in the UI, while persistence remains
  responsible for authoritative path uniqueness and duplicate handling.
- New picture candidates must still be persisted through `save_picture()`;
  never insert discovery results with a separate SQL path that bypasses cache
  and duplicate behavior.
