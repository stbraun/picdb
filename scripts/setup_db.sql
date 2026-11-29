

-- Database: mypics

-- DROP DATABASE mypics;

CREATE DATABASE mypics
WITH OWNER = postgres
ENCODING = 'UTF8'
TABLESPACE = pg_default
LC_COLLATE = 'C'
LC_CTYPE = 'C'
CONNECTION LIMIT = -1;


-- Sequence: public.groups_id_seq

-- DROP SEQUENCE public.groups_id_seq;

CREATE SEQUENCE public.groups_id_seq
INCREMENT 1
MINVALUE 1
MAXVALUE 9223372036854775807
START 1
CACHE 1;
ALTER TABLE public.groups_id_seq
  OWNER TO sb;

-- Sequence: public.pictures_id_seq

-- DROP SEQUENCE public.pictures_id_seq;

CREATE SEQUENCE public.pictures_id_seq
INCREMENT 1
MINVALUE 1
MAXVALUE 9223372036854775807
START 1
CACHE 1;
ALTER TABLE public.pictures_id_seq
  OWNER TO sb;

-- Sequence: public.tags_id_seq

-- DROP SEQUENCE public.tags_id_seq;

CREATE SEQUENCE public.tags_id_seq
INCREMENT 1
MINVALUE 1
MAXVALUE 9223372036854775807
START 1
CACHE 1;
ALTER TABLE public.tags_id_seq
  OWNER TO sb;


-- Table: public.tags

-- DROP TABLE public.tags;

CREATE TABLE public.tags
(
  id integer NOT NULL DEFAULT nextval('tags_id_seq'::regclass),
  identifier text NOT NULL,
  description text,
  parent integer,
  CONSTRAINT tags_primary_key PRIMARY KEY (id),
  CONSTRAINT tags_parent FOREIGN KEY (parent)
  REFERENCES public.tags (id) MATCH SIMPLE,
  CONSTRAINT tags_uq UNIQUE NULLS NOT DISTINCT (identifier, parent)
)
  WITH (
  OIDS=FALSE
);
ALTER TABLE public.tags
OWNER TO sb;


-- Table: public.pictures

-- DROP TABLE public.pictures;

CREATE TABLE public.pictures
(
  id integer NOT NULL DEFAULT nextval('pictures_id_seq'::regclass),
  description text,
  identifier text NOT NULL,
  path text NOT NULL,
  hash text,
  CONSTRAINT pictures_primary_key PRIMARY KEY (id),
  CONSTRAINT pictures_uq UNIQUE (path)
)
  WITH (
  OIDS=FALSE
);
ALTER TABLE public.pictures
OWNER TO sb;


-- Table: public.groups

-- DROP TABLE public.groups;

CREATE TABLE public.groups
(
  id integer NOT NULL DEFAULT nextval('groups_id_seq'::regclass),
  identifier text NOT NULL,
  description text,
  parent integer,
  CONSTRAINT groups_primary_key PRIMARY KEY (id),
  CONSTRAINT groups_parent FOREIGN KEY (parent)
  REFERENCES public.groups (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE RESTRICT,
  CONSTRAINT groups_uq UNIQUE NULLS NOT DISTINCT (identifier, parent)
)
  WITH (
  OIDS=FALSE
);
ALTER TABLE public.groups
OWNER TO sb;


-- Table: public.picture2group

-- DROP TABLE public.picture2group;

CREATE TABLE public.picture2group
(
  picture integer NOT NULL,
  "group" integer NOT NULL,
  CONSTRAINT p2g_primary_key PRIMARY KEY (picture, "group"),
  CONSTRAINT p2g_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE,
  CONSTRAINT p2g_group_fk FOREIGN KEY ("group")
  REFERENCES public.groups (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
)
  WITH (
  OIDS=FALSE
);
ALTER TABLE public.picture2group
OWNER TO sb;


-- Table: public.group2tag

-- DROP TABLE public.group2tag;

CREATE TABLE public.group2tag
(
  "group" integer NOT NULL,
  tag integer NOT NULL,
  CONSTRAINT g2t_primary_key PRIMARY KEY ("group", tag),
  CONSTRAINT g2t_group_fk FOREIGN KEY ("group")
  REFERENCES public.groups (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE,
  CONSTRAINT g2t_tag_fk FOREIGN KEY (tag)
  REFERENCES public.tags (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
)
  WITH (
  OIDS=FALSE
);
ALTER TABLE public.group2tag
OWNER TO sb;


-- Table: public.picture2tag

-- DROP TABLE public.picture2tag;

CREATE TABLE public.picture2tag
(
  picture integer NOT NULL,
  tag integer NOT NULL,
  CONSTRAINT p2t_primary_key PRIMARY KEY (picture, tag),
  CONSTRAINT p2t_picture_fk FOREIGN KEY (picture)
  REFERENCES public.pictures (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE,
  CONSTRAINT p2t_tag_fk FOREIGN KEY (tag)
  REFERENCES public.tags (id) MATCH SIMPLE
  ON UPDATE RESTRICT ON DELETE CASCADE
)
  WITH (
  OIDS=FALSE
);
ALTER TABLE public.picture2tag
OWNER TO sb;

CREATE INDEX IF NOT EXISTS picture2tag_picture_idx
ON public.picture2tag (picture);

CREATE INDEX IF NOT EXISTS picture2tag_tag_idx
ON public.picture2tag (tag);

CREATE INDEX IF NOT EXISTS picture2group_picture_idx
ON public.picture2group (picture);

CREATE INDEX IF NOT EXISTS picture2group_group_idx
ON public.picture2group ("group");

CREATE INDEX IF NOT EXISTS group2tag_group_idx
ON public.group2tag ("group");

CREATE INDEX IF NOT EXISTS group2tag_tag_idx
ON public.group2tag (tag);
