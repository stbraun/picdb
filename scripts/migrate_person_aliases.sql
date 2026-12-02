-- Add aliases of persons.
--
-- Needs scripts/migrate_persons.sql first. Only creates what is missing, so
-- it can be re-run safely. The whole migration runs in one transaction.
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_person_aliases.sql

BEGIN;

-- Table: public.person_aliases
-- Other names of a person. Names and aliases are unique together,
-- regardless of case (checked by the app).

CREATE TABLE IF NOT EXISTS public.person_aliases
(
  alias text NOT NULL,
  person integer NOT NULL,
  CONSTRAINT person_aliases_primary_key PRIMARY KEY (alias),
  CONSTRAINT person_aliases_person_fk FOREIGN KEY (person)
  REFERENCES public.persons (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.person_aliases
OWNER TO sb;

CREATE INDEX IF NOT EXISTS person_aliases_person_idx
ON public.person_aliases (person);

COMMIT;
