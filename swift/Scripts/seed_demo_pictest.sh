#!/bin/sh
# Seed pictest with demo pictures for trying the Swift app: the given files,
# a small tag and group hierarchy, one missing file and one duplicate pair.
# Everything uses UT_ identifiers, so test/cleardb.sql removes it again.
#
# Usage (from the repository root):
#   swift/Scripts/seed_demo_pictest.sh FILE...
#   swift/Scripts/seed_demo_pictest.sh /System/Library/Desktop\ Pictures/*.heic
#   ... try the app ...
#   psql -U sb -d pictest -p 5432 -f test/cleardb.sql

set -eu
[ "$#" -gt 0 ] || { echo "usage: $0 FILE..." >&2; exit 2; }

list=$(mktemp)
trap 'rm -f "$list"' EXIT
n=0
for file in "$@"; do
    n=$((n + 1))
    printf 'UT_D_%03d %s\t%s\n' "$n" "$(basename "$file")" "$file" >> "$list"
done

psql -v ON_ERROR_STOP=1 -q -U sb -d pictest -p 5432 <<SQL
BEGIN;
DO \$\$
BEGIN
  IF current_database() <> 'pictest' THEN
    RAISE EXCEPTION 'seed_demo_pictest.sh only runs on pictest, not %', current_database();
  END IF;
END
\$\$;

CREATE TEMP TABLE demo (identifier text, path text) ON COMMIT DROP;
\copy demo FROM '$list'
INSERT INTO pictures (identifier, path, description)
  SELECT identifier, path, 'demo picture' FROM demo;
INSERT INTO pictures (identifier, path, description)
  VALUES ('UT_D_missing.jpg', '/UT/demo/missing.jpg', 'file does not exist');

-- Tags: colors > blue, warm; kind > photo, video
INSERT INTO tags (identifier, description) VALUES
  ('UT_D_colors', 'demo: colors'), ('UT_D_kind', 'demo: kind of media');
INSERT INTO tags (identifier, description, parent)
  SELECT t.name, 'demo tag', p.id
  FROM (VALUES ('UT_D_blue', 'UT_D_colors'), ('UT_D_warm', 'UT_D_colors'),
               ('UT_D_photo', 'UT_D_kind'), ('UT_D_video', 'UT_D_kind')) AS t(name, parent)
  JOIN tags p ON p.identifier = t.parent AND p.parent IS NULL;

-- Groups: wallpapers > mac, imac; motion
INSERT INTO groups (identifier, description) VALUES
  ('UT_D_wallpapers', 'demo: desktop pictures'), ('UT_D_motion', 'demo: videos');
INSERT INTO groups (identifier, description, parent)
  SELECT g.name, 'demo group', p.id
  FROM (VALUES ('UT_D_mac', 'UT_D_wallpapers'), ('UT_D_imac', 'UT_D_wallpapers')) AS g(name, parent)
  JOIN groups p ON p.identifier = g.parent AND p.parent IS NULL;

-- Assignments always include the ancestor chain, as the app writes them.
CREATE TEMP TABLE want (picture int, tag text, grp text) ON COMMIT DROP;
INSERT INTO want
  SELECT p.id,
         CASE WHEN lower(p.path) ~ '\.(mov|mp4)$' THEN 'UT_D_video' ELSE 'UT_D_photo' END,
         CASE WHEN lower(p.path) ~ '\.(mov|mp4)$' THEN 'UT_D_motion'
              WHEN p.path ~ '/iMac' THEN 'UT_D_imac'
              WHEN p.path ~ '/Mac' THEN 'UT_D_mac' END
  FROM pictures p WHERE p.identifier LIKE 'UT\_D\_%' AND p.identifier <> 'UT_D_missing.jpg';
INSERT INTO want
  SELECT p.id, CASE WHEN p.path ~* 'blue' THEN 'UT_D_blue' ELSE 'UT_D_warm' END, NULL
  FROM pictures p WHERE p.identifier LIKE 'UT\_D\_%' AND p.path ~* '(blue|orange|red|yellow)';

INSERT INTO picture2tag (picture, tag)
  SELECT DISTINCT w.picture, t.id FROM want w JOIN tags c ON c.identifier = w.tag
  JOIN tags t ON t.id IN (c.id, c.parent) ON CONFLICT DO NOTHING;
INSERT INTO picture2group (picture, "group")
  SELECT DISTINCT w.picture, g.id FROM want w JOIN groups c ON c.identifier = w.grp
  JOIN groups g ON g.id IN (c.id, c.parent) ON CONFLICT DO NOTHING;
INSERT INTO group2tag ("group", tag)
  SELECT g.id, t.id FROM groups g, tags t
  WHERE g.identifier = 'UT_D_motion' AND t.identifier IN ('UT_D_kind', 'UT_D_video');

-- One duplicate pair (same hash).
UPDATE pictures SET hash = 'UT_demo_duplicate'
  WHERE id IN (SELECT id FROM pictures WHERE identifier LIKE 'UT\_D\_%' ORDER BY id LIMIT 2);
COMMIT;
SELECT count(*) AS demo_pictures FROM pictures WHERE identifier LIKE 'UT\_D\_%';
SQL
