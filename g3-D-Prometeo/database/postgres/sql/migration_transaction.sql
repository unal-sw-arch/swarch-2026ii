\getenv migration_domain PROMETEO_MIGRATION_DOMAIN
\getenv migration_version PROMETEO_MIGRATION_VERSION
\getenv migration_checksum PROMETEO_MIGRATION_CHECKSUM

BEGIN;
SELECT pg_advisory_xact_lock(
    hashtext('prometeo.' || :'migration_domain' || '.migrations')::bigint);
CREATE SCHEMA IF NOT EXISTS prometeo_migrations;
REVOKE ALL ON SCHEMA prometeo_migrations FROM PUBLIC;
CREATE TABLE IF NOT EXISTS prometeo_migrations.versions (
    version TEXT PRIMARY KEY,
    checksum TEXT NOT NULL,
    applied_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
REVOKE ALL ON prometeo_migrations.versions FROM PUBLIC;

SELECT EXISTS (
    SELECT FROM prometeo_migrations.versions WHERE version = :'migration_version'
) AS already_applied,
EXISTS (
    SELECT FROM prometeo_migrations.versions
    WHERE version = :'migration_version' AND checksum <> :'migration_checksum'
) AS checksum_changed
\gset

\if :checksum_changed
DO $guard$ BEGIN RAISE EXCEPTION 'Applied migration checksum changed'; END $guard$;
\endif

\if :already_applied
-- Intentionally preserve the existing schema and data.
\else
-- MIGRATION_BODY
INSERT INTO prometeo_migrations.versions (version, checksum)
VALUES (:'migration_version', :'migration_checksum');
\endif
COMMIT;
