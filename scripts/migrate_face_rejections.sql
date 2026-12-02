-- Add rejected persons of faces (Not ... in the context menu).
--
-- Needs scripts/migrate_persons.sql first. Only creates what is missing, so
-- it can be re-run safely. The whole migration runs in one transaction.
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_face_rejections.sql

BEGIN;

-- Table: public.face_rejections
-- The user said that the face does not show the person.

CREATE TABLE IF NOT EXISTS public.face_rejections
(
  face integer NOT NULL,
  person integer NOT NULL,
  CONSTRAINT face_rejections_primary_key PRIMARY KEY (face, person),
  CONSTRAINT face_rejections_face_fk FOREIGN KEY (face)
  REFERENCES public.faces (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE,
  CONSTRAINT face_rejections_person_fk FOREIGN KEY (person)
  REFERENCES public.persons (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.face_rejections
OWNER TO sb;

CREATE INDEX IF NOT EXISTS face_rejections_person_idx
ON public.face_rejections (person);

COMMIT;
