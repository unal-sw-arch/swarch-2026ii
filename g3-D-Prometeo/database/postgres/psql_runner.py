"""Run SQL files without secrets in argv, terminal output, or exception messages."""
import subprocess


class PsqlError(RuntimeError):
    pass


def run_sql(script, database, environment, *, contents=None):
    # -X ignores user psqlrc; never prompt or echo SQL/expanded secret variables.
    command = [
        "psql", "-X", "--no-password", "--dbname", database,
        "--set", "ON_ERROR_STOP=1", "--set", "ECHO=none",
        "--set", "VERBOSITY=terse", "--file", "-" if contents is not None else str(script),
    ]
    try:
        result = subprocess.run(
            command, env=dict(environment), text=True, capture_output=True, input=contents,
        )
    except FileNotFoundError:
        raise PsqlError("Se requiere psql >= 15 disponible en PATH") from None
    except OSError:
        raise PsqlError(f"No se pudo ejecutar {script.name}") from None
    if result.returncode:
        # psql/server errors may include expanded SQL, including credentials.
        raise PsqlError(f"Falló {script.name} en {database}; salida sensible omitida")
