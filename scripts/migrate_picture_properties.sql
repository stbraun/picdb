-- Add file and picture sizes of pictures (shown in the editor).
--
-- Only creates what is missing, so it can be re-run safely. The whole
-- migration runs in one transaction. Fill the table for registered
-- pictures afterwards with: picdb-tool measure-all <database>
--
-- Usage: psql -U sb -d <database> -p 5432 -v ON_ERROR_STOP=1 -f scripts/migrate_picture_properties.sql

BEGIN;

-- Table: public.picture_properties
-- File size in bytes and picture size in pixels, as displayed (EXIF
-- orientation applied). width and height are NULL where they cannot be
-- read (e.g. MPEG-1/2 videos). Filled on import, by Recalculate Hash and
-- Modified Files, and for existing pictures by picdb-tool measure-all.

CREATE TABLE IF NOT EXISTS public.picture_properties
(
  picture integer NOT NULL,
  file_size bigint NOT NULL,
  width integer,
  height integer,
  CONSTRAINT picture_properties_primary_key PRIMARY KEY (picture),
  CONSTRAINT picture_properties_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
);
ALTER TABLE public.picture_properties
OWNER TO sb;

COMMIT;
