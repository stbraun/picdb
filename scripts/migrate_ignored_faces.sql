-- Add faces marked as not relevant (bystanders, things that are no faces).
--
-- Needs scripts/migrate_persons.sql first. Only creates what is missing, so
-- it can be re-run safely. The whole migration runs in one transaction.
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_ignored_faces.sql

BEGIN;

-- Table: public.ignored_faces
-- The user said that the face is not relevant. Such faces have no person,
-- are not suggested for persons and do not count as faces not named yet.

CREATE TABLE IF NOT EXISTS public.ignored_faces
(
  face integer NOT NULL,
  CONSTRAINT ignored_faces_primary_key PRIMARY KEY (face),
  CONSTRAINT ignored_faces_face_fk FOREIGN KEY (face)
  REFERENCES public.faces (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.ignored_faces
OWNER TO sb;

COMMIT;
