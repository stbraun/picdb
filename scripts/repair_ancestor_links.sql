-- Add missing ancestor links to the assignment tables.
--
-- An assigned tag or group implies its complete ancestor chain. Moving tags
-- or groups in the hierarchy used to change only the parent, leaving
-- assignments without links to their new ancestors. This script adds every
-- missing ancestor link. It never removes rows: links left behind to old
-- ancestors cannot be told apart from deliberate assignments. The script is
-- idempotent and runs in one transaction.
--
-- Usage: psql -U sb -d <database> -p 5432 -f scripts/repair_ancestor_links.sql

BEGIN;

WITH RECURSIVE ancestors (owner, tag) AS (
  SELECT x.picture, t.parent
  FROM picture2tag x JOIN tags t ON t.id = x.tag
  WHERE t.parent IS NOT NULL
  UNION
  SELECT a.owner, t.parent
  FROM ancestors a JOIN tags t ON t.id = a.tag
  WHERE t.parent IS NOT NULL
)
INSERT INTO picture2tag (picture, tag)
SELECT owner, tag FROM ancestors
ON CONFLICT DO NOTHING;

WITH RECURSIVE ancestors (owner, tag) AS (
  SELECT x."group", t.parent
  FROM group2tag x JOIN tags t ON t.id = x.tag
  WHERE t.parent IS NOT NULL
  UNION
  SELECT a.owner, t.parent
  FROM ancestors a JOIN tags t ON t.id = a.tag
  WHERE t.parent IS NOT NULL
)
INSERT INTO group2tag ("group", tag)
SELECT owner, tag FROM ancestors
ON CONFLICT DO NOTHING;

WITH RECURSIVE ancestors (owner, grp) AS (
  SELECT x.picture, g.parent
  FROM picture2group x JOIN groups g ON g.id = x."group"
  WHERE g.parent IS NOT NULL
  UNION
  SELECT a.owner, g.parent
  FROM ancestors a JOIN groups g ON g.id = a.grp
  WHERE g.parent IS NOT NULL
)
INSERT INTO picture2group (picture, "group")
SELECT owner, grp FROM ancestors
ON CONFLICT DO NOTHING;

COMMIT;
