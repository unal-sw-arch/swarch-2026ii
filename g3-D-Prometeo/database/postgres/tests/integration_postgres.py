"""Opt-in real PostgreSQL checks; never starts infrastructure or drops resources."""
import os
from pathlib import Path
import subprocess
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from configuration import load_roles
from initialize import initialize
from passwords import verify_password
from seed_development import development_fixtures, seed


@unittest.skipUnless(
    os.environ.get("PROMETEO_POSTGRES_INTEGRATION") == "1",
    "Requiere servidor nuevo autorizado y PROMETEO_POSTGRES_INTEGRATION=1",
)
class PostgresIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.environment = dict(os.environ)
        cls.roles = load_roles(cls.environment)
        initialize(cls.environment)

    def query(self, database, sql, role=None, succeeds=True, connection_overrides=None):
        environment = dict(self.environment)
        if role:
            environment.update(
                PGUSER=role.username, PGPASSWORD=role.password,
                PGHOST=self.environment.get("PROMETEO_POSTGRES_TEST_HOST", "postgres"),
                PGSSLMODE="verify-full",
                PGSSLROOTCERT=self.environment.get("PGSSLROOTCERT", "/run/postgres_tls/ca.crt"),
            )
            environment.pop("PGPASSFILE", None)
            environment.pop("PGHOSTADDR", None)
        environment.update(connection_overrides or {})
        result = subprocess.run(
            ["psql", "-X", "--no-password", "--dbname", database,
             "-v", "ON_ERROR_STOP=1", "-At"],
            input=sql, text=True, capture_output=True, env=environment,
        )
        if succeeds:
            self.assertEqual(result.returncode, 0, f"Falló consulta en {database}")
        else:
            self.assertNotEqual(result.returncode, 0, f"Acceso indebido a {database}")
        return result.stdout.strip()

    def test_tcp_requires_tls_valid_ca_and_matching_hostname(self):
        import socket
        import tempfile
        host = self.environment.get("PROMETEO_POSTGRES_TEST_HOST", "postgres")
        ca = self.environment.get("PGSSLROOTCERT", "/run/postgres_tls/ca.crt")
        connection = dict(PGHOST=host, PGSSLMODE="verify-full", PGSSLROOTCERT=ca)
        self.assertEqual(self.query(
            "prometeo_identity",
            "SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid();",
            self.roles[0], connection_overrides=connection,
        ), "t")
        self.query(
            "prometeo_identity", "SELECT 1;", self.roles[0], succeeds=False,
            connection_overrides=dict(connection, PGSSLMODE="disable"),
        )
        self.query(
            "prometeo_identity", "SELECT 1;", self.roles[0], succeeds=False,
            connection_overrides=dict(
                connection, PGHOST="certificate-hostname-mismatch.invalid",
                PGHOSTADDR=socket.gethostbyname(host),
            ),
        )
        with tempfile.TemporaryDirectory() as directory:
            certificate = Path(directory) / "untrusted.crt"
            subprocess.run(
                ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                 "-subj", "/CN=Untrusted integration test CA", "-keyout",
                 str(Path(directory) / "untrusted.key"), "-out", str(certificate)],
                check=True, capture_output=True,
            )
            self.query(
                "prometeo_identity", "SELECT 1;", self.roles[0], succeeds=False,
                connection_overrides=dict(connection, PGSSLROOTCERT=str(certificate)),
            )

    def test_separate_databases_and_no_public_connect(self):
        for own in self.roles:
            self.assertEqual(self.query(
                own.database,
                "SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid();", own,
            ), "t")
            self.assertEqual(self.query(own.database, """
                SELECT count(*) FROM pg_database d,
                LATERAL aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) a
                WHERE d.datname = current_database()
                  AND a.grantee = 0 AND a.privilege_type = 'CONNECT';
            """), "0")
            for other in self.roles:
                if other != own:
                    self.query(other.database, "SELECT 1;", own, succeeds=False)

    def test_only_identity_users_table_and_expected_shape(self):
        for index, role in enumerate(self.roles):
            tables = self.query(role.database, """
                SELECT tablename FROM pg_tables
                WHERE schemaname = 'public' ORDER BY tablename;
            """)
            self.assertEqual(tables, "dpop_replays\nusers" if index == 0 else "")
        self.assertEqual(self.query("prometeo_identity", """
            SELECT string_agg(column_name, ',' ORDER BY ordinal_position)
            FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = 'users';
        """), "id,name,role,username,password_hash")
        self.query("prometeo_identity", """
            BEGIN;
            INSERT INTO public.users (name, role, username, password_hash)
            VALUES ('invalid', 'kitchen', 'invalid-role', 'not-a-hash');
            ROLLBACK;
        """, self.roles[0], succeeds=False)
        for role in self.roles:
            self.query(role.database, "CREATE TABLE public.forbidden (id int);",
                       role, succeeds=False)
        self.query("prometeo_identity", "DELETE FROM prometeo_migrations.versions;",
                   self.roles[0], succeeds=False)

    def test_replay_uniqueness_and_expired_cleanup_are_atomic_and_persistent(self):
        import uuid
        jti = str(uuid.uuid4())
        insert = f"""
            INSERT INTO public.dpop_replays (jkt, jti, expires_at)
            VALUES ('integration-key', '{jti}', CURRENT_TIMESTAMP - INTERVAL '1 second')
            ON CONFLICT (jkt, jti) DO NOTHING RETURNING jti;
        """
        self.assertIn(jti, self.query("prometeo_identity", insert, self.roles[0]))
        # Separate connections model replay after a process restart.
        self.assertNotIn(jti, self.query("prometeo_identity", insert, self.roles[0]))
        self.assertEqual(self.query("prometeo_identity", """
            SELECT indexdef FROM pg_indexes WHERE schemaname = 'public'
              AND indexname = 'dpop_replays_expires_at_idx';
        """).split(" USING ")[-1], "btree (expires_at)")
        self.query("prometeo_identity", """
            DELETE FROM public.dpop_replays WHERE expires_at < CURRENT_TIMESTAMP;
        """, self.roles[0])
        self.assertEqual(self.query("prometeo_identity", f"""
            SELECT count(*) FROM public.dpop_replays WHERE jti = '{jti}';
        """, self.roles[0]), "0")

    def test_versions_are_recorded_and_changed_checksums_refused(self):
        from psql_runner import PsqlError, run_sql
        self.assertEqual(self.query("prometeo_identity", """
            SELECT string_agg(version, ',' ORDER BY version)
            FROM prometeo_migrations.versions;
        """), "0001,0002")
        template = (
            Path(__file__).resolve().parents[1] / "sql/migration_transaction.sql"
        ).read_text()
        environment = dict(
            self.environment, PROMETEO_MIGRATION_VERSION="0001",
            PROMETEO_MIGRATION_CHECKSUM="intentionally-different",
        )
        with self.assertRaises(PsqlError):
            run_sql(Path("0001_users.sql"), "prometeo_identity", environment,
                    contents=template.replace("-- MIGRATION_BODY", "SELECT 1;"))

    def test_reinitialization_and_development_seed_are_idempotent(self):
        environment = dict(self.environment, PROMETEO_ENV="development")
        seed(environment, enabled=True)
        sql = "SELECT row_to_json(u) FROM public.users u ORDER BY username;"
        before = self.query("prometeo_identity", sql, self.roles[0])
        initialize(self.environment)
        seed(environment, enabled=True)
        after = self.query("prometeo_identity", sql, self.roles[0])
        self.assertEqual(after, before)
        import json
        rows = [json.loads(line) for line in after.splitlines()]
        self.assertEqual(len(rows), 2)
        for row, password in zip(rows, ("admin", "1234567890@Bc")):
            self.assertTrue(verify_password(password, row["password_hash"]))

    def test_seed_sql_itself_rejects_production_even_with_explicit_marker(self):
        from psql_runner import PsqlError, run_sql
        environment = dict(
            self.environment, PROMETEO_ENV="production",
            PROMETEO_ENABLE_DEVELOPMENT_FIXTURES="1",
            PGUSER=self.roles[0].username, PGPASSWORD=self.roles[0].password,
        )
        # Supply valid fixtures too: missing parameters must not be the reason
        # this production attempt fails.
        for index, fixture in enumerate(development_fixtures()):
            for key, value in fixture.items():
                environment[f"PROMETEO_FIXTURE_{index}_{key.upper()}"] = value
        with self.assertRaises(PsqlError):
            run_sql(Path(__file__).resolve().parents[1] / "seeds/development.sql",
                    "prometeo_identity", environment)


if __name__ == "__main__":
    unittest.main()
