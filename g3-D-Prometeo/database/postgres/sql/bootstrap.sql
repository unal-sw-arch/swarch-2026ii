-- psql >= 15. Called only after Python validates every required credential.
\getenv identity_user PROMETEO_IDENTITY_DB_USER
\getenv identity_password PROMETEO_IDENTITY_DB_PASSWORD
\getenv catalog_user PROMETEO_CATALOG_DB_USER
\getenv catalog_password PROMETEO_CATALOG_DB_PASSWORD
\getenv operation_user PROMETEO_OPERATION_DB_USER
\getenv operation_password PROMETEO_OPERATION_DB_PASSWORD

-- Store only role names for the preflight guard, never passwords.
SELECT set_config('prometeo.identity_user', :'identity_user', false),
       set_config('prometeo.catalog_user', :'catalog_user', false),
       set_config('prometeo.operation_user', :'operation_user', false);

DO $guard$
DECLARE
    service_name text;
    service_oid oid;
BEGIN
    IF NOT (SELECT rolsuper FROM pg_roles WHERE rolname = current_user) THEN
        RAISE EXCEPTION 'Initializer requires a dedicated cluster administrator';
    END IF;
    FOREACH service_name IN ARRAY ARRAY[
        current_setting('prometeo.identity_user'),
        current_setting('prometeo.catalog_user'),
        current_setting('prometeo.operation_user')
    ] LOOP
        SELECT oid INTO service_oid FROM pg_roles WHERE rolname = service_name;
        IF EXISTS (SELECT FROM pg_roles WHERE oid = service_oid AND
            (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls))
            OR EXISTS (SELECT FROM pg_auth_members
                WHERE member = service_oid OR roleid = service_oid) THEN
            RAISE EXCEPTION 'Existing service role has unsafe privileges or memberships';
        END IF;
    END LOOP;
    IF EXISTS (
        SELECT FROM pg_database
        WHERE datname IN ('prometeo_identity', 'prometeo_catalog', 'prometeo_operation')
          AND datdba <> (SELECT oid FROM pg_roles WHERE rolname = current_user)
    ) THEN
        RAISE EXCEPTION 'Existing domain database is not owned by this initializer';
    END IF;
END
$guard$;

SELECT format('CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS',
              username)
FROM (VALUES (:'identity_user'), (:'catalog_user'), (:'operation_user')) AS configured(username)
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = username)
\gexec

-- Passwords enter as psql SQL-literal parameters, then format %L (not interpolation).
SELECT format('ALTER ROLE %I LOGIN NOINHERIT PASSWORD %L', username, password)
FROM (VALUES (:'identity_user', :'identity_password'),
             (:'catalog_user', :'catalog_password'),
             (:'operation_user', :'operation_password')) AS configured(username, password)
\gexec

-- CREATE DATABASE cannot run inside a transaction. New databases stay closed
-- until their CONNECT ACLs have been restricted.
-- A single initialization writer is required; interruption is safely rerunnable.
SELECT format('CREATE DATABASE %I OWNER %I ALLOW_CONNECTIONS false', database_name, current_user)
FROM (VALUES ('prometeo_identity'), ('prometeo_catalog'), ('prometeo_operation'))
     AS configured(database_name)
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = database_name)
\gexec

-- Strip all public and cross-domain grants, including TEMPORARY.
REVOKE ALL ON DATABASE prometeo_identity, prometeo_catalog, prometeo_operation FROM PUBLIC;
REVOKE ALL ON DATABASE prometeo_identity, prometeo_catalog, prometeo_operation
    FROM :"identity_user", :"catalog_user", :"operation_user";
GRANT CONNECT ON DATABASE prometeo_identity TO :"identity_user";
GRANT CONNECT ON DATABASE prometeo_catalog TO :"catalog_user";
GRANT CONNECT ON DATABASE prometeo_operation TO :"operation_user";
ALTER DATABASE prometeo_identity ALLOW_CONNECTIONS true;
ALTER DATABASE prometeo_catalog ALLOW_CONNECTIONS true;
ALTER DATABASE prometeo_operation ALLOW_CONNECTIONS true;
