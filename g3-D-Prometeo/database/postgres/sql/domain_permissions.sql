\getenv domain_user PROMETEO_DOMAIN_DB_USER
\getenv identity_user PROMETEO_IDENTITY_DB_USER
\getenv catalog_user PROMETEO_CATALOG_DB_USER
\getenv operation_user PROMETEO_OPERATION_DB_USER

BEGIN;
REVOKE ALL ON SCHEMA public FROM PUBLIC,
    :"identity_user", :"catalog_user", :"operation_user";
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC,
    :"identity_user", :"catalog_user", :"operation_user";
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC,
    :"identity_user", :"catalog_user", :"operation_user";
GRANT USAGE ON SCHEMA public TO :"domain_user";
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO :"domain_user";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO :"domain_user";

-- Applies to future objects created by this same migration administrator.
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO :"domain_user";
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO :"domain_user";
COMMIT;
