Database ER Diagram — PicDB

This document describes the PicDB database model and provides a Mermaid ER diagram plus example SQL queries and inserts.

Background
- The schema is defined in `scripts/setup_db.sql` and includes tables: `pictures`, `tags`, `groups`, `persons`, `face_scans`, `faces`, `face_rejections`, `ignored_faces`, `person_aliases` (face recognition), `picture_content` (filter by content), `picture_properties` (file size and picture size), `picture_text` (text recognized in pictures), `tag_flags` (up to five flagged tags with a color), and the association tables `picture2tag`, `picture2group`, `group2tag`.
- `faces` and `face_scans` are deleted with their picture. Deleting a person keeps the faces but removes the name. `picture_content` is deleted with its picture, too. Older databases get these tables from `scripts/migrate_persons.sql`, then `scripts/migrate_face_rejections.sql`, `scripts/migrate_person_aliases.sql` and `scripts/migrate_ignored_faces.sql` (faces marked as not relevant, deleted with their face); `picture_content` from `scripts/migrate_picture_content.sql`. `picture_properties` is deleted with its picture; older databases get it from `scripts/migrate_picture_properties.sql`, then `picdb-tool measure-all` fills it. `picture_text` is deleted with its picture; older databases get it from `scripts/migrate_picture_text.sql`, then `picdb-tool recognize-text` fills it. `tag_flags` is deleted with its tag; older databases get it from `scripts/migrate_tag_flags.sql` (the app limits it to five rows).
- All association tables reference their entities with `ON DELETE CASCADE` foreign keys. Databases created before `picture2tag` and `picture2group` had them can be upgraded with `scripts/migrate_join_table_fks.sql`, which first removes orphaned assignment rows.

ER diagram (Mermaid)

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

Example SQL (inserts)

```sql
-- Use the IDs returned by each insert for all relationships. Identifiers are
-- labels/search values and may be repeated in different hierarchy branches.
-- Tags
INSERT INTO tags (identifier, description, parent) VALUES ('nature', 'Nature photos', NULL) RETURNING id \gset tag_nature_
INSERT INTO tags (identifier, description, parent) VALUES ('landscape', 'Landscape photos', :'tag_nature_id') RETURNING id \gset tag_landscape_

-- Pictures
INSERT INTO pictures (identifier, path, description) VALUES ('IMG_0001', '/path/to/IMG_0001.jpg', 'Sunset at the beach') RETURNING id \gset picture_0001_
INSERT INTO pictures (identifier, path, description) VALUES ('IMG_0002', '/path/to/IMG_0002.jpg', 'Mountain view') RETURNING id \gset picture_0002_

-- Groups
INSERT INTO groups (identifier, description, parent) VALUES ('vacation', 'Vacation photos', NULL) RETURNING id \gset group_vacation_
INSERT INTO groups (identifier, description, parent) VALUES ('europe_trip', 'Europe 2020', :'group_vacation_id') RETURNING id \gset group_europe_trip_

-- Linking
INSERT INTO picture2tag (picture, tag)
  VALUES (:'picture_0001_id', :'tag_nature_id');

INSERT INTO picture2group (picture, "group")
  VALUES (:'picture_0001_id', :'group_vacation_id');

INSERT INTO group2tag ("group", tag)
  VALUES (:'group_vacation_id', :'tag_nature_id');
```

Example queries

```sql
-- Find all pictures tagged with `nature`
SELECT p.id, p.identifier, p.path
FROM pictures p
JOIN picture2tag p2t ON p.id = p2t.picture
JOIN tags t ON p2t.tag = t.id
WHERE t.identifier = 'nature';

-- List pictures in the `vacation` group
SELECT p.id, p.identifier, p.path
FROM pictures p
JOIN picture2group p2g ON p.id = p2g.picture
JOIN groups g ON p2g."group" = g.id
WHERE g.identifier = 'vacation';
```

Notes
- The Mermaid diagram renders on GitHub and many Markdown viewers that support Mermaid. If your viewer doesn't render Mermaid, use a Mermaid live editor or export tools to create an image.
- For the canonical DDL, see `scripts/setup_db.sql`.
- Database-backed tests should always be followed by:

  ```bash
  psql -U sb -d pictest -p 5432 -f test/cleardb.sql
  ```

  The cleanup script removes `UT_*` fixture rows from the `picture2tag`, `picture2group`, and `group2tag` association tables before deleting the generated `tags`, `pictures`, `groups`, and `persons` rows so the test database remains hermetic.

End of document
