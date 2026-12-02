-- Add embeddings of pictures (filter by content).
--
-- Only creates what is missing, so it can be re-run safely. The whole
-- migration runs in one transaction.
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_picture_content.sql

BEGIN;

-- Table: public.picture_content
-- What pictures show, as embeddings for the search by description. stamp
-- tells the analyzed version of the file, model the embedding model;
-- embedding holds little-endian 32-bit floats.

CREATE TABLE IF NOT EXISTS public.picture_content
(
  picture integer NOT NULL,
  model text NOT NULL,
  stamp text NOT NULL,
  embedding bytea NOT NULL,
  CONSTRAINT picture_content_primary_key PRIMARY KEY (picture),
  CONSTRAINT picture_content_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.picture_content
OWNER TO sb;

COMMIT;
