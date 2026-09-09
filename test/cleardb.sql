DELETE FROM picture2tag
WHERE picture IN (SELECT id FROM pictures WHERE identifier LIKE 'UT_%');

DELETE FROM picture2group
WHERE picture IN (SELECT id FROM pictures WHERE identifier LIKE 'UT_%');

DELETE FROM group2tag
WHERE "group" IN (SELECT id FROM groups WHERE identifier LIKE 'UT_%');

DELETE FROM group2tag
WHERE tag IN (SELECT id FROM tags WHERE identifier LIKE 'UT_%');

DELETE FROM tags WHERE identifier LIKE 'UT_%';
DELETE FROM pictures WHERE identifier LIKE 'UT_%';
DELETE FROM groups WHERE identifier LIKE 'UT_%';