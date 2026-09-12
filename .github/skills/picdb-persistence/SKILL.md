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
- Call `.clear()` on caches when the persistence connection is reset or reinitialized.

### 3. Database Schema Reference
- `pictures (id, identifier, path, description, hash)` — `hash` is SHA-256 for duplicate detection.
- `tags (id, identifier, description, parent)`
- `groups (id, identifier, description, parent)`
- Join tables: `picture2tag (picture, tag)`, `picture2group (picture, "group")`, `group2tag ("group", tag)`.
