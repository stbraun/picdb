-- Role picdb_app: what PicDB and picdb-tool need, and nothing more.
--
-- PicDB only reads and writes rows. Connecting as the owner of the tables,
-- or as a superuser, would also let it (or anyone who reaches the server
-- in its name) drop tables, read other databases and, as a superuser, run
-- shell commands through COPY ... TO PROGRAM. picdb_app cannot.
--
-- Run it once per PicDB database, as the owner of its tables (they are
-- created and migrated by that role; see setup_db.sql), e.g.:
--
--   psql -U sb -d npix -f scripts/create_app_role.sql
--   psql -U sb -d mypics -f scripts/create_app_role.sql
--
-- Then give the role a password (never put it in a script or a command
-- line, where it ends up in the shell history):
--
--   psql -U sb -d postgres -c '\password picdb_app'
--
-- and enter picdb_app and that password in PicDB > Settings > Database
-- (Save and Reconnect). picdb-tool uses the same settings. Schema changes
-- (setup_db.sql, migrate_*.sql) still run as the owner; tables they create
-- get the same rights automatically (default privileges below).
--
-- Idempotent: run it again after adding a database or a table created by
-- another role.

\set ON_ERROR_STOP on

-- The role is the same for all databases of the server.
DO $$
BEGIN
  IF current_user = 'picdb_app' THEN
    RAISE EXCEPTION 'Run this script as the owner of the PicDB tables, not as picdb_app';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'picdb_app') THEN
    CREATE ROLE picdb_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT
      NOREPLICATION NOBYPASSRLS;
  ELSE
    -- In case it was created otherwise before.
    ALTER ROLE picdb_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT
      NOREPLICATION NOBYPASSRLS;
  END IF;
  EXECUTE format('GRANT CONNECT ON DATABASE %I TO picdb_app', current_database());
END
$$;

GRANT USAGE ON SCHEMA public TO picdb_app;

-- Rows only. UPDATE also covers PicDB's LOCK TABLE tag_flags
-- IN SHARE ROW EXCLUSIVE MODE (Repository+Flags.swift).
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO picdb_app;
-- nextval() for new ids.
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO picdb_app;

-- Tables and sequences the owner creates later (migrations) get the same.
DO $$
BEGIN
  EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public '
                 'GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO picdb_app', current_user);
  EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public '
                 'GRANT USAGE, SELECT ON SEQUENCES TO picdb_app', current_user);
END
$$;

-- What picdb_app may do here, for a check.
SELECT table_name, string_agg(privilege_type, ', ' ORDER BY privilege_type) AS rights
FROM information_schema.role_table_grants
WHERE grantee = 'picdb_app' AND table_schema = 'public'
GROUP BY table_name ORDER BY table_name;
