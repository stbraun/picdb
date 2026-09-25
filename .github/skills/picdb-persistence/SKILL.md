---
name: picdb-persistence
description: 'Query optimization and database persistence layer guidelines for PicDB. Use when modifying SQL queries in persistence.py, adding bulk retrieval methods, avoiding N+1 queries, managing LRU caches, or handling image/tag/group relations.'
user-invocable: true
---

# PicDB Persistence & Query Optimization

## When to Use
- Adding or modifying queries in `picdb/persistence.py`.
- Working with entity models (`Picture`, `Group`, `Tag`) and their relationship tables.
- Optimizing data loading performance for large collections (10k–50k+ items).

## Critical Performance Patterns

## Object Identity

- Address persisted objects and relationship rows by their numeric database `id`/model `key`.
- Treat `identifier` as a user-facing label or search value only; it is not a stable unique reference across hierarchy branches.
- Use `retrieve_*_by_key()` for refreshes, mutations, and relationship operations. Name-based retrieval is appropriate only for explicit search or CLI input, and must not silently select one object when multiple matches are possible.
- The `test/cleardb.sql` identifier predicates are a controlled `UT_*` fixture cleanup mechanism, not application object addressing.

### 1. Preventing N+1 Query Anti-Patterns
When fetching multiple entities, never hydrate child relations (tags for pictures, pictures/tags for groups) in a per-row loop:

- **Batch Tag Fetching for Pictures**:
  Use `_batch_tags_for_pictures(picture_ids)` which performs a single `SELECT ... WHERE p2t.picture IN (...)` join query.
- **Batch Tag Fetching for Groups**:
  Use `_batch_tags_for_groups(group_ids)` with `SELECT ... WHERE g2t.group IN (...)`.
- **Batch Picture Fetching for Groups**:
  Use `_batch_pictures_for_groups(group_ids)` with `SELECT ... WHERE p2g.group IN (...)`.

Pass pre-fetched batches directly into `_create_picture(..., tags=tags)` or `_create_group(..., pictures=pics, tags=tags)`.

### 2. Cache Synchronization
- `_PICTURE_CACHE`, `_GROUP_CACHE`, `_TAG_CACHE` (`picdb/cache.py` LRUCache instances).
- When mutating or deleting records (`update_picture`, `delete_picture`, etc.), always invalidate/remove the entry from the corresponding LRU cache.
- This also applies to relationship-mutating methods that change a cached
  entity's assigned tags/pictures/groups without a full row update:
  `add_tag_to_picture`/`remove_tag_from_picture` must invalidate
  `_PICTURE_CACHE` for the picture; `add_picture_to_group`/
  `remove_picture_from_group` must invalidate `_GROUP_CACHE` for every
  affected group key (the group and its ancestors); `add_tag_to_group`/
  `remove_tag_from_group` must invalidate `_GROUP_CACHE` for the group.
  Skipping this leaves stale cached tags/pictures on an entity until the
  cache is cleared or evicted, even though the join tables are correct.
- Call `.clear()` on caches when the persistence connection is reset or reinitialized.

### 3. Tag and Group Assignment Rules

- A tag assigned to a picture implies its complete parent chain. Persist the
  selected tag and every ancestor through the root in `picture2tag`.
- Treat ancestor links as implicit selector context. When saving a picture,
  expand its desired tag set with all ancestors before calculating additions
  and removals. Otherwise a later save can delete the implicit parent links.
- Tag assignment must be idempotent: do not create duplicate `picture2tag`
  rows when a parent is already linked directly or through another child tag.
- Removing an explicit leaf tag removes its hierarchy-only ancestors only up
  to the first ancestor that still has another assigned sibling branch.
  Removing a ancestor tag removes its selected descendant subtree.
- Assigning a picture to a group implies its complete ancestor chain. Persist
  the selected group and every ancestor through the root in `picture2group`.
- Removing a picture from a group also removes it from that group's complete
  descendant subtree. Remove ancestor memberships only while no remaining
  assigned group has that ancestor in its parent chain.
- Tags assigned to a group follow the same hierarchy rules as tags assigned
  to a picture: persist every ancestor in `group2tag`, preserve implicit
  ancestors across later saves, and remove hierarchy-only ancestors only when
  no sibling branch still requires them.
- When dragging a tag or group within the hierarchy, ensure that all affected child and parent relationships are updated consistently in the corresponding join tables (`picture2tag`, `group2tag`, `picture2group`).

### 4. Database Schema Reference
- `pictures (id, identifier, path, description, hash)` — `hash` is SHA-256 for duplicate detection.
- `tags (id, identifier, description, parent)`
- `groups (id, identifier, description, parent)`
- Join tables: `picture2tag (picture, tag)`, `picture2group (picture, "group")`, `group2tag ("group", tag)`.

### 5. Filesystem Discovery
- Use `retrieve_all_picture_paths()` when comparing a filesystem scan with
  registered pictures. It must return only the path set and avoid hydrating
  picture objects or tags.
- Filesystem discovery is performed in the UI, while persistence remains
  responsible for authoritative path uniqueness and duplicate handling.
- New picture candidates must still be persisted through `save_picture()`;
  never insert discovery results with a separate SQL path that bypasses cache
  and duplicate behavior.
