Database ER Diagram — PicDB

This document describes the PicDB database model and provides a Mermaid ER diagram plus example SQL queries and inserts.

Background
- The schema is defined in `scripts/setup_db.sql` and includes tables: `pictures`, `tags`, `groups`, and the association tables `picture2tag`, `picture2group`, `group2tag`.

ER diagram (Mermaid)

```mermaid
erDiagram
    PICTURES {
      INTEGER id PK
      TEXT identifier
      TEXT path
      TEXT description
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
    TAGS ||--o{ TAGS : parent_child
    GROUPS ||--o{ GROUPS : parent_child
```

Example SQL (inserts)

```sql
-- Tags
INSERT INTO tags (identifier, description, parent) VALUES ('nature', 'Nature photos', NULL);
INSERT INTO tags (identifier, description, parent) VALUES ('landscape', 'Landscape photos', (SELECT id FROM tags WHERE identifier = 'nature'));

-- Pictures
INSERT INTO pictures (identifier, path, description) VALUES ('IMG_0001', '/path/to/IMG_0001.jpg', 'Sunset at the beach');
INSERT INTO pictures (identifier, path, description) VALUES ('IMG_0002', '/path/to/IMG_0002.jpg', 'Mountain view');

-- Groups
INSERT INTO groups (identifier, description, parent) VALUES ('vacation', 'Vacation photos', NULL);
INSERT INTO groups (identifier, description, parent) VALUES ('europe_trip', 'Europe 2020', (SELECT id FROM groups WHERE identifier = 'vacation'));

-- Linking
INSERT INTO picture2tag (picture, tag)
  VALUES ((SELECT id FROM pictures WHERE identifier = 'IMG_0001'), (SELECT id FROM tags WHERE identifier = 'nature'));

INSERT INTO picture2group (picture, "group")
  VALUES ((SELECT id FROM pictures WHERE identifier = 'IMG_0001'), (SELECT id FROM groups WHERE identifier = 'vacation'));

INSERT INTO group2tag ("group", tag)
  VALUES ((SELECT id FROM groups WHERE identifier = 'vacation'), (SELECT id FROM tags WHERE identifier = 'nature'));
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
  psql -U sb -d npix -p 5432 -f test/cleardb.sql
  ```

  The cleanup script removes `UT_*` fixture rows from the `picture2tag`, `picture2group`, and `group2tag` association tables before deleting the generated `tags`, `pictures`, and `groups` rows so the test database remains hermetic.

End of document
