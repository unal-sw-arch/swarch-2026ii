"""Safe, local preflight by default; --execute requires separate load authorization."""
import argparse
import csv
import os
from pathlib import Path
import re
import resource
import shutil
import signal
import stat
import subprocess
import sys
from urllib.parse import urlsplit

from result_validation import JTL_FIELDS, PHASE_FIELDS, analyse_results, result_ok

DIRECTORY = Path(__file__).resolve().parent
REPOSITORY = DIRECTORY.parents[2]
HEADER = ["username", "password", "hall_id", "product_1_id",
          "product_2_id", "product_3_id"]
# Formato de ``laboratory_05/environment/seed_load_data.py`` (P3). Se acepta tal
# cual, sin obligar a reescribir el CSV privado que P3 entrega a P2.
P3_HEADER = ["username", "password", "user_id", "hall_id"] + [
    f"product_id_{index}" for index in range(1, 6)]
CSV_LAYOUTS = {
    tuple(HEADER): (2, (3, 4, 5)),
    tuple(P3_HEADER): (3, (4, 5, 6)),
}
REQUEST_DEADLINE_SECONDS = 15


class PreflightError(ValueError):
    """Messages contain fixed codes only, never offending input."""


class GeneratorStopUnconfirmed(RuntimeError):
    """OS did not confirm termination; never claim cleanup succeeded."""


class SafeArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        # argparse normally echoes the rejected value, which could be a secret.
        self.exit(2, "INVALID_ARGUMENTS: use --help; values omitted\n")


def outside_repository(path):
    resolved = path.resolve()
    if resolved.is_relative_to(REPOSITORY):
        raise PreflightError("PRIVATE_PATH_MUST_BE_OUTSIDE_REPOSITORY")
    return resolved


def private_file(path):
    if not path.is_absolute() or path.is_symlink():
        raise PreflightError("PRIVATE_FILE_MUST_BE_ABSOLUTE_AND_NOT_SYMLINK")
    resolved = outside_repository(path)
    info = resolved.stat()
    if not stat.S_ISREG(info.st_mode) or stat.S_IMODE(info.st_mode) != 0o600:
        raise PreflightError("PRIVATE_FILE_MUST_BE_REGULAR_MODE_0600")
    if info.st_uid != os.getuid():
        raise PreflightError("PRIVATE_FILE_MUST_BELONG_TO_CURRENT_USER")
    return resolved


def validate_csv(path):
    if path.stat().st_size > 200_000:
        raise PreflightError("CSV_TOO_LARGE")
    with path.open(encoding="utf-8", newline="") as source:
        # Multiline fields are deliberately excluded in both Python and Groovy.
        lines = source.read().splitlines()
    if len(lines) != 21:
        raise PreflightError("CSV_EXPECTS_HEADER_AND_20_ROWS")
    rows = list(csv.reader(lines, strict=True))
    layout = CSV_LAYOUTS.get(tuple(rows[0]))
    if layout is None:
        raise PreflightError("CSV_HEADER_MISMATCH")
    hall_index, product_indexes = layout
    usernames = set()
    for row in rows[1:]:
        if len(row) != len(rows[0]) or any(ord(char) < 32 or ord(char) == 127
                                           for cell in row for char in cell):
            raise PreflightError("CSV_INVALID_ROW")
        username, password = row[0], row[1]
        if not 3 <= len(username) <= 80 or username != username.strip().lower():
            raise PreflightError("CSV_INVALID_USERNAME")
        if not 12 <= len(password) <= 4096:
            raise PreflightError("CSV_INVALID_PASSWORD_LENGTH")
        identifiers = [row[hall_index], *(row[index] for index in product_indexes)]
        if any(not re.fullmatch(r"[1-9][0-9]{0,18}", item) or
               int(item) > 2**63 - 1 for item in identifiers):
            raise PreflightError("CSV_INVALID_POSITIVE_ID")
        usernames.add(username)
    if len(usernames) != 20:
        raise PreflightError("CSV_EXPECTS_20_DISTINCT_WAITERS")


def validate_origin(origin):
    parsed = urlsplit(origin)
    if (parsed.scheme != "https" or not parsed.hostname or parsed.path or
            parsed.username is not None or parsed.password is not None or
            "?" in origin or "#" in origin or parsed.port == 0):
        raise PreflightError("EXPECTS_EXACT_HTTPS_ORIGIN_NO_TRAILING_SLASH")


def validate_timing(users, rampup, duration, warmup):
    if not 1 <= users <= 10_000 or min(rampup, warmup) < 0:
        raise PreflightError("INVALID_TIMING_OR_USERS")
    if max(rampup, duration, warmup) > 86_400 or duration <= warmup + rampup:
        raise PreflightError("DURATION_MUST_EXCEED_WARMUP_PLUS_RAMPUP")


def new_output(path):
    if not path.is_absolute():
        raise PreflightError("OUTPUT_MUST_BE_ABSOLUTE")
    resolved = outside_repository(path)
    if path.is_symlink() or resolved.exists() or not resolved.parent.is_dir():
        raise PreflightError("OUTPUT_MUST_BE_NEW_IN_EXISTING_PRIVATE_DIRECTORY")
    parent = resolved.parent.stat()
    if parent.st_uid != os.getuid() or stat.S_IMODE(parent.st_mode) & 0o077:
        raise PreflightError("OUTPUT_PARENT_MUST_BE_OWNED_MODE_0700")
    return resolved


def execution_budget(*, duration, warmup):
    """20 sequential logins, nominal traffic, 3-step drain/phase, 120s local margin."""
    drains = 2 if warmup else 1
    return (20 * REQUEST_DEADLINE_SECONDS + duration +
            drains * 3 * REQUEST_DEADLINE_SECONDS + 120)


def trusted_launcher(path):
    """Layout guard, not attestation: operator must trust this distribution/JDK."""
    launcher = Path(path).resolve()
    home = launcher.parent.parent
    if (launcher.parent.name != "bin" or
            not (home / "bin" / "ApacheJMeter.jar").is_file() or
            (home / "bin" / "setenv.sh").exists()):
        raise PreflightError("EXPECTS_TRUSTED_DISTRIBUTION_WITHOUT_SETENV")
    return launcher


def child_environment(java_home, inherited):
    # Start empty: unknown shell/JVM injection channels must not be inherited.
    allowed = ("HOME", "PATH", "LANG", "LC_ALL", "TZ", "USER", "LOGNAME",
               "PROMETEO_PERF_TRUSTSTORE_PASSWORD")
    environment = {name: inherited[name] for name in allowed if name in inherited}
    environment["PATH"] = os.defpath
    environment["JAVA_HOME"] = str(java_home.resolve())
    environment["JVM_ARGS"] = (
        "-Djdk.httpclient.disableRetryConnect=true "
        "-Djdk.httpclient.enableAllMethodRetry=false "
        "-Djdk.internal.httpclient.disableHostnameVerification=false "
        "-XX:-HeapDumpOnOutOfMemoryError -XX:ErrorFile=/dev/null "
        "-XX:+DisableAttachMechanism")
    return environment


def bounded_process(command, *, environment, timeout):
    def private_child():
        os.umask(0o077)
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    process = subprocess.Popen(command, env=environment, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, start_new_session=True,
                               preexec_fn=private_child)
    try:
        return process.wait(timeout=timeout)
    except BaseException:
        # Only this newly-created session; never search/kill other Java processes.
        for action in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(process.pid, action)
            except ProcessLookupError:
                pass
            except OSError:
                raise GeneratorStopUnconfirmed() from None
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                continue
        if process.returncode is None:
            raise GeneratorStopUnconfirmed() from None
        raise


def initialize_outputs(jtl, phases):
    # JMeter 5.6.3 cannot reliably append to a pre-existing EMPTY CSV.
    # Reserve private files atomically and seed only their actual schemas.
    for output, fields in ((jtl, JTL_FIELDS), (phases, PHASE_FIELDS)):
        descriptor = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            stream.write(",".join(fields) + "\n")


def parser():
    result = SafeArgumentParser(description=__doc__)
    result.add_argument("--execute", action="store_true",
                        help="Only after explicit authorization for real server load")
    result.add_argument("--jmeter", default=shutil.which("jmeter"))
    result.add_argument("--mode", choices=("smoke", "load"), default="smoke")
    result.add_argument("--java-home", type=Path, required=True)
    result.add_argument("-Jorigin", required=True)
    result.add_argument("-Jusers", type=int, default=1)
    result.add_argument("-Jrampup", type=int, default=0)
    result.add_argument("-Jduration", type=int, default=60)
    result.add_argument("-Jwarmup", type=int, default=0)
    result.add_argument("--credentials-csv", type=Path, required=True)
    result.add_argument("--truststore", type=Path, required=True)
    result.add_argument("--jtl", type=Path, required=True)
    result.add_argument("--phase-metadata", type=Path, required=True)
    return result


def main(arguments=None):
    args = parser().parse_args(arguments)
    try:
        validate_origin(args.Jorigin)
        validate_timing(args.Jusers, args.Jrampup, args.Jduration, args.Jwarmup)
        credentials = private_file(args.credentials_csv)
        truststore = private_file(args.truststore)
        if not os.environ.get("PROMETEO_PERF_TRUSTSTORE_PASSWORD"):
            raise PreflightError("MISSING_TRUSTSTORE_PASSWORD_ENV")
        jtl, phases = new_output(args.jtl), new_output(args.phase_metadata)
        if jtl == phases:
            raise PreflightError("OUTPUT_PATHS_MUST_DIFFER")
        if (not args.jmeter or not Path(args.jmeter).is_file() or
                not os.access(args.jmeter, os.X_OK)):
            raise PreflightError("JMETER_EXECUTABLE_NOT_FOUND")
        if (not (args.java_home / "bin" / "java").is_file() or
                not os.access(args.java_home / "bin" / "java", os.X_OK)):
            raise PreflightError("JAVA_HOME_NOT_FOUND")
        launcher = trusted_launcher(args.jmeter)
        validate_csv(credentials)
        if not args.execute:
            print("PREFLIGHT_LOCAL_OK: no network; runtime version, PKCS12/CA and TLS not tested")
            return 0
        # No output files are created until --execute; never overwrite existing evidence.
        initialize_outputs(jtl, phases)
        command = [
            str(launcher), "-n", "-t", str(DIRECTORY / "order_flow.jmx"),
            "-i", str(DIRECTORY / "quiet_log4j2.xml"),
            "-p", str(DIRECTORY / "safe_results.properties"),
            "-l", str(jtl), "-j", "/dev/null", "-L", "OFF",
            f"-Jplan_dir={DIRECTORY}", f"-Jorigin={args.Jorigin}",
            f"-Jusers={args.Jusers}", f"-Jrampup={args.Jrampup}",
            f"-Jduration={args.Jduration}", f"-Jwarmup={args.Jwarmup}",
            f"-Jrequest_timeout_ms={REQUEST_DEADLINE_SECONDS * 1000}",
            f"-Jcredentials_csv={credentials}", f"-Jtruststore={truststore}",
            f"-Jphase_metadata={phases}",
        ]
        environment = child_environment(args.java_home, os.environ)
        # Suppress all raw runtime diagnostics: exceptions can echo body/header values.
        try:
            returncode = bounded_process(command, environment=environment,
                timeout=execution_budget(duration=args.Jduration, warmup=args.Jwarmup))
        except (subprocess.TimeoutExpired, KeyboardInterrupt, GeneratorStopUnconfirmed) as error:
            # Keep evidence untouched except an explicit invalidation marker.
            try:
                with phases.open("a", encoding="utf-8") as output:
                    reason = ("INVALID_STOP_UNCONFIRMED" if isinstance(error, GeneratorStopUnconfirmed)
                              else "INVALID_GLOBAL_TIMEOUT" if isinstance(error, subprocess.TimeoutExpired)
                              else "INVALID_INTERRUPTED")
                    output.write(reason + ",,,,,,,\n")
            except OSError:
                pass
            print("RUN_INVALID_STOP_UNCONFIRMED: manual process inspection required"
                  if isinstance(error, GeneratorStopUnconfirmed) else
                  "RUN_INVALID_STOPPED: process stopped; partial evidence retained",
                  file=sys.stderr)
            return 2
        report = analyse_results(jtl, phases, users=args.Jusers, warmup=args.Jwarmup,
                                 rampup=args.Jrampup, duration=args.Jduration)
        if returncode != 0 or not report["valid"]:
            print("RUN_INVALID: generator, timing or evidence incomplete; no retry", file=sys.stderr)
            return 2
        if report["errors"]:
            print("SMOKE_FAILED" if args.mode == "smoke" else
                  "LOAD_ANALYSABLE_WITH_ERRORS: retain overload evidence", file=sys.stderr)
            return 1
        print("RUN_COMPLETED: validate TLS negatives, timing and generator CPU before acceptance")
        return 0
    except PreflightError as error:
        # Only our own fixed-code errors are printable, never parser/OS exceptions.
        print("PREFLIGHT_FAILED: " + str(error), file=sys.stderr)
        return 2
    except (OSError, ValueError, csv.Error):
        # Never print exceptions or arguments; either might include credentials.
        print("PREFLIGHT_OR_RUN_FAILED: validate paths, private permissions, CSV, "
              "timing, password environment and local dependencies", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
