-- Defense in depth: direct execution must also fail closed outside development.
\getenv seed_environment PROMETEO_ENV
\getenv seed_enabled PROMETEO_ENABLE_DEVELOPMENT_FIXTURES
SELECT :'seed_environment' = 'development' AND :'seed_enabled' = '1'
    AS development_allowed
\gset
\if :development_allowed
-- Continue only with both gates.
\else
DO $guard$ BEGIN RAISE EXCEPTION 'Development fixtures are disabled'; END $guard$;
\endif

\getenv fixture_0_name PROMETEO_FIXTURE_0_NAME
\getenv fixture_0_username PROMETEO_FIXTURE_0_USERNAME
\getenv fixture_0_role PROMETEO_FIXTURE_0_ROLE
\getenv fixture_0_hash PROMETEO_FIXTURE_0_PASSWORD_HASH
\getenv fixture_1_name PROMETEO_FIXTURE_1_NAME
\getenv fixture_1_username PROMETEO_FIXTURE_1_USERNAME
\getenv fixture_1_role PROMETEO_FIXTURE_1_ROLE
\getenv fixture_1_hash PROMETEO_FIXTURE_1_PASSWORD_HASH

BEGIN;
INSERT INTO public.users (name, role, username, password_hash) VALUES
    (:'fixture_0_name', :'fixture_0_role', :'fixture_0_username', :'fixture_0_hash'),
    (:'fixture_1_name', :'fixture_1_role', :'fixture_1_username', :'fixture_1_hash')
ON CONFLICT (username) DO NOTHING;
COMMIT;
