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

    def test_expected_tables_per_domain_identity_shape_and_no_service_ddl(self):
        for index, role in enumerate(self.roles):
            tables = self.query(role.database, """
                SELECT tablename FROM pg_tables
                WHERE schemaname = 'public' ORDER BY tablename;
            """)
            expected = (
                "dpop_replays\nsessions\nusers",
                "category_product_positions\ndpop_replays\ningredient_categories\n"
                "ingredients\nmenu\nmenu_categories\nmenu_halls\nproduct_halls\n"
                "product_ingredients\nproducts",
                "activity_log\ncatalog_products\ndpop_replays\nemployee_halls\n"
                "hall\nhall_tables\nhall_walls\norder_items\norder_payments\n"
                "orders\ntable_group_members\ntable_groups",
            )
            self.assertEqual(tables, expected[index])
        self.assertEqual(self.query("prometeo_identity", """
            SELECT string_agg(column_name, ',' ORDER BY ordinal_position)
            FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = 'users';
        """), "id,name,role,username,password_hash,active")
        self.assertEqual(self.query("prometeo_identity", """
            SELECT string_agg(column_name, ',' ORDER BY ordinal_position)
            FROM information_schema.columns
            WHERE table_schema = 'public' AND table_name = 'sessions';
        """), "sid,user_id,client,jkt,issued_at,expires_at,revoked_at")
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

    def test_sessions_constraints_and_idempotent_revocation(self):
        import secrets
        seed(dict(self.environment, PROMETEO_ENV="development"), enabled=True)
        user_id = self.query("prometeo_identity", """
            SELECT id FROM public.users WHERE username = 'admin';
        """, self.roles[0])
        self.assertTrue(user_id.isdigit())
        sid = secrets.token_urlsafe(32)
        other_sid = secrets.token_urlsafe(32)
        jkt = secrets.token_urlsafe(32)
        self.assertEqual(len(sid), 43)
        insert = f"""
            INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
            VALUES ('{sid}', {user_id}, 'admin', '{jkt}',
                    CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours');
        """
        try:
            self.query("prometeo_identity", insert, self.roles[0])
            self.assertEqual(self.query("prometeo_identity", f"""
                SELECT string_agg(indexname, ',' ORDER BY indexname)
                FROM pg_indexes
                WHERE schemaname = 'public' AND tablename = 'sessions';
            """), "sessions_expires_at_idx,sessions_pkey,sessions_user_id_idx")
            self.assertEqual(self.query("prometeo_identity", """
                SELECT confdeltype FROM pg_constraint
                WHERE conrelid = 'public.sessions'::regclass AND contype = 'f';
            """), "a")
            self.query("prometeo_identity", f"""
                UPDATE public.sessions SET revoked_at = COALESCE(revoked_at, CURRENT_TIMESTAMP)
                WHERE sid = '{sid}';
            """, self.roles[0])
            revoked_at = self.query("prometeo_identity", f"""
                SELECT revoked_at FROM public.sessions WHERE sid = '{sid}';
            """, self.roles[0])
            self.query("prometeo_identity", f"""
                UPDATE public.sessions
                SET revoked_at = COALESCE(revoked_at, CURRENT_TIMESTAMP + INTERVAL '1 hour')
                WHERE sid = '{sid}';
            """, self.roles[0])
            self.assertEqual(self.query("prometeo_identity", f"""
                SELECT revoked_at FROM public.sessions WHERE sid = '{sid}';
            """, self.roles[0]), revoked_at)
            negatives = [
                f"""INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
                    VALUES ('{sid}', {user_id}, 'admin', '{jkt}',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours');""",
                f"""INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
                    VALUES ('{other_sid[:-1]}', {user_id}, 'admin', '{jkt}',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours');""",
                f"""INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
                    VALUES ('{other_sid}', {user_id}, 'web', '{jkt}',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours');""",
                f"""INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
                    VALUES ('{other_sid}', {user_id}, 'admin', '{jkt}x',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours');""",
                f"""INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
                    VALUES ('{other_sid}', {user_id}, 'admin', '{jkt}',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);""",
                f"""INSERT INTO public.sessions
                        (sid, user_id, client, jkt, issued_at, expires_at, revoked_at)
                    VALUES ('{other_sid}', {user_id}, 'admin', '{jkt}',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours',
                            CURRENT_TIMESTAMP - INTERVAL '1 second');""",
                f"""INSERT INTO public.sessions (sid, user_id, client, jkt, issued_at, expires_at)
                    VALUES ('{other_sid}', 2000000000, 'admin', '{jkt}',
                            CURRENT_TIMESTAMP, CURRENT_TIMESTAMP + INTERVAL '12 hours');""",
            ]
            for sql in negatives:
                with self.subTest(sql=sql):
                    self.query("prometeo_identity", "BEGIN;\n" + sql + "\nROLLBACK;",
                               self.roles[0], succeeds=False)
        finally:
            self.query("prometeo_identity", f"""
                DELETE FROM public.sessions WHERE sid IN ('{sid}', '{other_sid}');
            """, self.roles[0])

    def test_versions_are_recorded_and_changed_checksums_refused(self):
        from psql_runner import PsqlError, run_sql
        from migrations import ROOT, migration_checksum
        self.assertEqual(self.query("prometeo_identity", """
            SELECT string_agg(version, ',' ORDER BY version)
            FROM prometeo_migrations.versions;
        """), "0001,0002,0003")
        template = (
            Path(__file__).resolve().parents[1] / "sql/migration_transaction.sql"
        ).read_text()
        environment = dict(
            self.environment, PROMETEO_MIGRATION_VERSION="0001",
            PROMETEO_MIGRATION_DOMAIN="identity",
            PROMETEO_MIGRATION_CHECKSUM="intentionally-different",
        )
        with self.assertRaises(PsqlError):
            run_sql(Path("0001_users.sql"), "prometeo_identity", environment,
                    contents=template.replace("-- MIGRATION_BODY", "SELECT 1;"))
        self.assertEqual(self.query("prometeo_identity", """
            SELECT checksum FROM prometeo_migrations.versions WHERE version = '0003';
        """), migration_checksum(ROOT / "migrations/identity/0003_sessions.sql"))
        environment["PROMETEO_MIGRATION_VERSION"] = "0003"
        with self.assertRaises(PsqlError):
            run_sql(Path("0003_sessions.sql"), "prometeo_identity", environment,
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

    def test_catalog_constraints_and_seed_preserve_existing_data(self):
        role = self.roles[1]
        environment = dict(self.environment, PROMETEO_ENV="development")
        seed(environment, enabled=True)
        snapshot_sql = """
            SELECT json_build_array(
                (SELECT json_agg(m) FROM public.menu m),
                (SELECT json_agg(c) FROM public.menu_categories c),
                (SELECT json_agg(p) FROM public.products p));
        """
        before = self.query(role.database, snapshot_sql, role)
        seed(environment, enabled=True)
        self.assertEqual(self.query(role.database, snapshot_sql, role), before)
        # Every negative case is rolled back by connection close, including
        # the setup statements before the rejected operation.
        setup = """
            BEGIN;
            INSERT INTO public.menu(name) VALUES ('constraint-test') RETURNING id \\gset m_
            INSERT INTO public.menu_categories(menu_id,name,position)
                VALUES (:m_id,'root',0) RETURNING id \\gset root_
            INSERT INTO public.menu_categories(menu_id,name,parent_category_id,position)
                VALUES (:m_id,'child',:root_id,0) RETURNING id \\gset child_
        """
        negatives = [
            "UPDATE public.menu_categories SET parent_category_id=:child_id WHERE id=:root_id;",
            "UPDATE public.menu_categories SET is_special=true WHERE id=:child_id;",
            "INSERT INTO public.menu_categories(menu_id,name,position) VALUES (:m_id,'duplicate',0);",
            "INSERT INTO public.products(name,value,menu_id,category_id) VALUES ('bad',-1,:m_id,:root_id);",
            "INSERT INTO public.menu_halls(menu_id,hall_id) VALUES (:m_id,0);",
            """INSERT INTO public.menu_halls(menu_id,hall_id,is_primary) VALUES (:m_id,99,true);
               INSERT INTO public.menu(name) VALUES ('other-menu') RETURNING id \\gset other_
               INSERT INTO public.menu_halls(menu_id,hall_id,is_primary) VALUES (:other_id,99,true);""",
            """INSERT INTO public.menu(name) VALUES ('other-menu') RETURNING id \\gset other_
               INSERT INTO public.products(name,value,menu_id,category_id)
               VALUES ('bad',1,:other_id,:root_id);""",
            """INSERT INTO public.products(name,value,menu_id,category_id)
               VALUES ('a',0,:m_id,:root_id) RETURNING id \\gset p_
               INSERT INTO public.category_product_positions VALUES (:root_id,:p_id,0);
               INSERT INTO public.products(name,value,menu_id,category_id)
               VALUES ('b',0,:m_id,:root_id) RETURNING id \\gset q_
               INSERT INTO public.category_product_positions VALUES (:root_id,:q_id,0);""",
        ]
        for sql in negatives:
            with self.subTest(sql=sql):
                self.query(role.database, setup + sql, role, succeeds=False)
        self.query(role.database, setup + """
            INSERT INTO public.products(name,value,menu_id,category_id)
                VALUES ('valid',0,:m_id,:root_id) RETURNING id \\gset p_
            UPDATE public.products SET is_active=false WHERE id=:p_id;
            ROLLBACK;
        """, role)
        from concurrent.futures import ThreadPoolExecutor
        from psql_runner import run_sql
        catalog_environment = dict(
            environment, PGUSER=role.username, PGPASSWORD=role.password,
            PROMETEO_ENABLE_DEVELOPMENT_FIXTURES="1",
        )
        catalog_environment.pop("PGPASSFILE", None)
        script = Path(__file__).resolve().parents[1] / "seeds/catalog_development.sql"
        with ThreadPoolExecutor(max_workers=2) as executor:
            attempts = [
                executor.submit(run_sql, script, role.database, catalog_environment)
                for _ in range(2)
            ]
            for attempt in attempts:
                attempt.result()
        self.assertEqual(self.query(role.database, snapshot_sql, role), before)
        for domain_role in self.roles[:2]:
            self.assertEqual(self.query(domain_role.database, """
                SELECT string_agg(version, ',' ORDER BY version)
                FROM prometeo_migrations.versions;
            """), "0001,0002,0003" if domain_role.domain == "identity" else "0001,0002,0003")
            self.query(domain_role.database, """
                BEGIN;
                INSERT INTO public.dpop_replays VALUES ('catalog-check','jti',now());
                INSERT INTO public.dpop_replays VALUES ('catalog-check','jti',now());
            """, domain_role, succeeds=False)

    def test_operation_schema_shape_and_absent_status_or_history(self):
        role = self.roles[2]
        self.assertEqual(self.query(role.database, """
            SELECT string_agg(table_name || ':' || column_name, ','
                              ORDER BY table_name, ordinal_position)
            FROM information_schema.columns WHERE table_schema = 'public';
        """), (
            "dpop_replays:jkt,dpop_replays:jti,dpop_replays:expires_at,"
            "employee_halls:user_id,employee_halls:hall_id,"
            "hall:id,hall:name,hall:hidden_at,hall:layout_version,"
            "hall:permissions_version,hall:created_at,hall:updated_at,"
            "hall_tables:id,hall_tables:hall_id,hall_tables:identifier,"
            "hall_tables:x,hall_tables:y,hall_tables:width,hall_tables:height,"
            "hall_tables:rotation,"
            "hall_walls:id,hall_walls:hall_id,hall_walls:x,hall_walls:y,"
            "hall_walls:width,hall_walls:height,hall_walls:rotation,"
            "table_group_members:group_id,table_group_members:table_id,"
            "table_groups:id,table_groups:hall_id,table_groups:visible_identifier,"
            "table_groups:created_at"
        ))
        self.assertEqual(self.query(role.database, """
            SELECT count(*) FROM information_schema.columns
            WHERE table_schema = 'public' AND column_name = 'status';
        """), "0")
        self.assertEqual(self.query(role.database, """
            SELECT count(*) FROM pg_tables WHERE schemaname = 'public'
              AND tablename ~ '(history|event|log|audit)';
        """), "0")
        self.assertEqual(self.query(role.database, """
            SELECT count(*) FROM pg_constraint
            WHERE contype = 'f' AND connamespace = 'public'::regnamespace;
        """), "6")
        self.assertEqual(self.query(role.database, """
            SELECT count(*) FROM pg_constraint
            WHERE contype = 'f' AND connamespace = 'public'::regnamespace
              AND confdeltype <> 'r';
        """), "0")
        self.assertEqual(self.query(role.database, """
            SELECT string_agg(conrelid::regclass::text || ':' ||
                              pg_get_constraintdef(oid), ','
                              ORDER BY conrelid::regclass::text)
            FROM pg_constraint
            WHERE contype = 'p' AND connamespace = 'public'::regnamespace;
        """), (
            "dpop_replays:PRIMARY KEY (jkt, jti),"
            "employee_halls:PRIMARY KEY (user_id, hall_id),"
            "hall:PRIMARY KEY (id),hall_tables:PRIMARY KEY (id),"
            "hall_walls:PRIMARY KEY (id),"
            "table_group_members:PRIMARY KEY (group_id, table_id),"
            "table_groups:PRIMARY KEY (id)"
        ))
        self.assertIn("1|1|t|t|t", self.query(role.database, """
            BEGIN;
            INSERT INTO public.hall(name) VALUES ('defaults-check')
            RETURNING layout_version, permissions_version,
                      hidden_at IS NULL, created_at IS NOT NULL,
                      updated_at IS NOT NULL;
            ROLLBACK;
        """, role).splitlines())

    def test_operation_constraints_and_logical_hiding(self):
        role = self.roles[2]
        setup = """
            BEGIN;
            INSERT INTO public.hall(name) VALUES ('layout-a') RETURNING id \\gset h_
            INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height)
                VALUES (:h_id,'T1',0,0,80,80) RETURNING id \\gset t_
            INSERT INTO public.hall_walls(hall_id,x,y,width,height)
                VALUES (:h_id,0,0,200,100);
            INSERT INTO public.table_groups(hall_id,visible_identifier)
                VALUES (:h_id,'G1') RETURNING id \\gset g_
            INSERT INTO public.table_group_members(group_id,table_id)
                VALUES (:g_id,:t_id);
            INSERT INTO public.employee_halls(user_id,hall_id) VALUES (7,:h_id);
        """
        negatives = [
            "INSERT INTO public.hall(name) VALUES ('layout-a');",
            "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height)"
            " VALUES (:h_id,'T1',1,1,10,10);",
            "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height)"
            " VALUES (:h_id,'T2',1,1,0,10);",
            "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height)"
            " VALUES (:h_id,'T3',1,1,10,-1);",
            "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height,rotation)"
            " VALUES (:h_id,'T4',1,1,10,10,360);",
            "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height,rotation)"
            " VALUES (:h_id,'T5',1,1,10,10,-1);",
            "INSERT INTO public.hall_walls(hall_id,x,y,width,height,rotation)"
            " VALUES (:h_id,0,0,0,10,0);",
            "INSERT INTO public.table_groups(hall_id,visible_identifier)"
            " VALUES (:h_id,'G1');",
            "INSERT INTO public.table_group_members(group_id,table_id)"
            " VALUES (999999,:t_id);",
            "INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height)"
            " VALUES (999999,'orphan',0,0,10,10);",
            "INSERT INTO public.table_group_members(group_id,table_id)"
            " SELECT :g_id, id FROM public.hall_tables WHERE identifier = 'T1';",
            "INSERT INTO public.employee_halls(user_id,hall_id) VALUES (0,:h_id);",
            "DELETE FROM public.hall WHERE id = :h_id;",
        ]
        for sql in negatives:
            with self.subTest(sql=sql):
                self.query(role.database, setup + sql, role, succeeds=False)
        self.query(role.database, setup + """
            INSERT INTO public.hall(name) VALUES ('layout-b') RETURNING id \\gset o_
            INSERT INTO public.hall_tables(hall_id,identifier,x,y,width,height)
                VALUES (:o_id,'T1',0,0,10,10);
            ROLLBACK;
        """, role)
        self.assertIn("1:1", self.query(role.database, setup + """
            UPDATE public.hall SET hidden_at = CURRENT_TIMESTAMP WHERE id = :h_id;
            SELECT count(*) || ':' || (SELECT count(*) FROM public.hall_tables)
            FROM public.hall WHERE id = :h_id AND hidden_at IS NOT NULL;
            ROLLBACK;
        """, role).splitlines())

    def test_operation_replay_uniqueness_and_expired_cleanup_are_atomic(self):
        role = self.roles[2]
        import uuid
        jti = str(uuid.uuid4())
        insert = f"""
            INSERT INTO public.dpop_replays (jkt, jti, expires_at)
            VALUES ('operation-key', '{jti}', CURRENT_TIMESTAMP - INTERVAL '1 second')
            ON CONFLICT (jkt, jti) DO NOTHING RETURNING jti;
        """
        self.assertIn(jti, self.query(role.database, insert, role))
        self.assertNotIn(jti, self.query(role.database, insert, role))
        self.assertEqual(self.query(role.database, """
            SELECT indexdef FROM pg_indexes WHERE schemaname = 'public'
              AND indexname = 'dpop_replays_expires_at_idx';
        """).split(" USING ")[-1], "btree (expires_at)")
        self.query(role.database, """
            DELETE FROM public.dpop_replays WHERE expires_at < CURRENT_TIMESTAMP;
        """, role)
        self.assertEqual(self.query(role.database, f"""
            SELECT count(*) FROM public.dpop_replays WHERE jti = '{jti}';
        """, role), "0")

    def test_operation_versions_are_recorded_and_reexecution_is_idempotent(self):
        from migrations import ROOT, migrate_operation, migration_checksum
        from psql_runner import PsqlError, run_sql
        role = self.roles[2]
        versions = (
            "SELECT version,checksum,applied_at "
            "FROM prometeo_migrations.versions ORDER BY version;"
        )
        before = self.query(role.database, versions)
        migrate_operation(self.environment)
        self.assertEqual(self.query(role.database, versions), before)
        self.assertEqual(self.query(role.database, """
            SELECT string_agg(version, ',' ORDER BY version)
            FROM prometeo_migrations.versions;
        """), "0001,0002")
        self.assertEqual(self.query(role.database, """
            SELECT checksum FROM prometeo_migrations.versions WHERE version = '0001';
        """), migration_checksum(ROOT / "migrations/operation/0001_operation_layout.sql"))
        self.assertEqual(self.query(role.database, """
            SELECT checksum FROM prometeo_migrations.versions WHERE version = '0002';
        """), migration_checksum(ROOT / "migrations/operation/0002_dpop_replays.sql"))
        template = (
            Path(__file__).resolve().parents[1] / "sql/migration_transaction.sql"
        ).read_text()
        with self.assertRaises(PsqlError):
            run_sql(Path("0001_operation_layout.sql"), role.database, dict(
                self.environment, PROMETEO_MIGRATION_DOMAIN="operation",
                PROMETEO_MIGRATION_VERSION="0001",
                PROMETEO_MIGRATION_CHECKSUM="intentionally-different",
            ), contents=template.replace("-- MIGRATION_BODY", "SELECT 1;"))
        self.assertEqual(self.query(role.database, versions), before)

    def test_product_value_safe_integer_limits_and_migration_reexecution(self):
        from migrations import migrate_catalog
        from psql_runner import PsqlError, run_sql
        role = self.roles[1]
        self.assertEqual(self.query(role.database, """
            SELECT data_type FROM information_schema.columns
            WHERE table_schema='public' AND table_name='products' AND column_name='value';
        """), "bigint")
        statement = """
            BEGIN;
            INSERT INTO public.products(name,value,menu_id,category_id)
            SELECT 'value-boundary', {value}, menu_id, id
            FROM public.menu_categories ORDER BY id LIMIT 1
            RETURNING value;
            ROLLBACK;
        """
        # Seed guarantees at least one category without changing existing data.
        seed(dict(self.environment, PROMETEO_ENV="development"), enabled=True)
        for value in (2147483648, 9007199254740991):
            with self.subTest(value=value):
                self.assertIn(str(value), self.query(
                    role.database, statement.format(value=value), role,
                ))
        for value in (-1, 9007199254740992):
            with self.subTest(value=value):
                self.query(role.database, statement.format(value=value), role, succeeds=False)
        versions = "SELECT version,checksum,applied_at FROM prometeo_migrations.versions ORDER BY version;"
        before = self.query(role.database, versions)
        migrate_catalog(self.environment)
        self.assertEqual(self.query(role.database, versions), before)
        template = (Path(__file__).resolve().parents[1] / "sql/migration_transaction.sql").read_text()
        with self.assertRaises(PsqlError):
            run_sql(Path("0003_product_value_bigint.sql"), role.database, dict(
                self.environment, PROMETEO_MIGRATION_DOMAIN="catalog",
                PROMETEO_MIGRATION_VERSION="0003",
                PROMETEO_MIGRATION_CHECKSUM="intentionally-different",
            ), contents=template.replace("-- MIGRATION_BODY", "SELECT 1;"))
        self.assertEqual(self.query(role.database, versions), before)

    def test_concurrent_catalog_reparenting_cannot_create_cycle(self):
        for isolation in ("READ COMMITTED", "REPEATABLE READ"):
            with self.subTest(isolation=isolation):
                self.check_concurrent_reparenting(isolation)

    def check_concurrent_reparenting(self, isolation):
        from concurrent.futures import ThreadPoolExecutor
        import uuid
        role = self.roles[1]
        name = "race-" + uuid.uuid4().hex
        ids = self.query(role.database, f"""
            WITH m AS (
                INSERT INTO public.menu(name) VALUES ('{name}') RETURNING id
            )
            INSERT INTO public.menu_categories(menu_id,name,position)
            SELECT id, 'a', 0 FROM m
            UNION ALL SELECT id, 'b', 1 FROM m
            RETURNING id;
        """, role).splitlines()
        # psql also emits its command tag.
        a, b = [int(value) for value in ids if value.isdigit()]

        def reparent(child, parent):
            environment = dict(
                self.environment, PGUSER=role.username, PGPASSWORD=role.password,
                PGHOST=self.environment.get("PROMETEO_POSTGRES_TEST_HOST", "postgres"),
                PGSSLMODE="verify-full",
                PGSSLROOTCERT=self.environment.get("PGSSLROOTCERT", "/run/postgres_tls/ca.crt"),
            )
            environment.pop("PGPASSFILE", None)
            environment.pop("PGHOSTADDR", None)
            return subprocess.run(
                ["psql", "-X", "--no-password", "--dbname", role.database,
                 "-v", "ON_ERROR_STOP=1", "-At"],
                input=f"""BEGIN ISOLATION LEVEL {isolation};
                    SET LOCAL statement_timeout='5s';
                    UPDATE public.menu_categories SET parent_category_id={parent}
                    WHERE id={child};
                    SELECT pg_sleep(0.2);
                    COMMIT;""",
                text=True, capture_output=True, env=environment,
            )

        with ThreadPoolExecutor(max_workers=2) as executor:
            first = executor.submit(reparent, a, b)
            second = executor.submit(reparent, b, a)
            results = [first.result(), second.result()]
        self.assertEqual(sorted(result.returncode == 0 for result in results), [False, True])
        self.assertTrue(any(
            "cycles" in result.stderr or "deadlock" in result.stderr
            or "serialize" in result.stderr
            for result in results if result.returncode
        ))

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
        catalog = self.roles[1]
        environment.update(PGUSER=catalog.username, PGPASSWORD=catalog.password)
        with self.assertRaises(PsqlError):
            run_sql(Path(__file__).resolve().parents[1] / "seeds/catalog_development.sql",
                    catalog.database, environment)


if __name__ == "__main__":
    unittest.main()
