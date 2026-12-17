"""Read-only Docker/resource snapshots. Run beside JMeter, not inside a sampler."""
import argparse
from datetime import datetime, timezone
import json
import subprocess
import time


def command(*args):
    result = subprocess.run(args, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=20)
    if result.returncode:
        return {"error": result.stderr.strip(), "exit_code": result.returncode}
    return result.stdout.strip()


def ids(project, services):
    result = []
    for service in services:
        output = command("docker", "ps", "-q", "--filter", f"label=com.docker.compose.project={project}",
                         "--filter", f"label=com.docker.compose.service={service}")
        if isinstance(output, str):
            result.extend(output.splitlines())
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", default="mvp1", help="Project owning the measured Streaming containers")
    parser.add_argument("--data-project", default="mvp1", help="Project owning PostgreSQL, Redis and MinIO")
    parser.add_argument("--seconds", type=int, default=380)
    parser.add_argument("--interval", type=float, default=2)
    parser.add_argument("--dependency-interval", type=float, default=15)
    args = parser.parse_args()
    if args.seconds < 1 or args.interval < 1 or args.dependency_interval < 5:
        parser.error("Use positive duration, resource interval >=1 and dependency interval >=5")
    data = {service: ids(args.data_project, [service]) for service in ("metadataba-db", "redis", "videos-db")}
    started, next_dependencies = time.monotonic(), 0
    while time.monotonic() - started < args.seconds:
        timestamp = datetime.now(timezone.utc).isoformat()
        containers = ids(args.project, ["streaming-service", "streaming-load-balancer"])
        containers += [identifier for group in data.values() for identifier in group]
        containers = list(dict.fromkeys(containers))
        stats = command("docker", "stats", "--no-stream", "--format", "{{json .}}", *containers) if containers else {"error": "No target containers"}
        record = {"timestamp": timestamp, "kind": "resources", "project": args.project,
                  "containers": [json.loads(line) for line in stats.splitlines()] if isinstance(stats, str) else stats}
        print(json.dumps(record), flush=True)
        now = time.monotonic() - started
        if now >= next_dependencies:
            postgres = data["metadataba-db"]
            redis = data["redis"]
            if postgres:
                query = ("SELECT json_build_object('database',datname,'connections',numbackends,"
                         "'commits',xact_commit,'rollbacks',xact_rollback,'blocks_read',blks_read,"
                         "'blocks_hit',blks_hit,'tuples_returned',tup_returned,'temp_bytes',temp_bytes,"
                         "'deadlocks',deadlocks) FROM pg_stat_database WHERE datname=current_database(); "
                         "SELECT json_build_object('state',state,'wait_type',wait_event_type,'connections',count(*)) "
                         "FROM pg_stat_activity WHERE datname=current_database() GROUP BY state,wait_event_type;")
                shell = 'exec psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -At -c "$1"'
                output = command("docker", "exec", postgres[0], "sh", "-c", shell, "lab05-metrics", query)
                print(json.dumps({"timestamp": timestamp, "kind": "postgres", "data": output}), flush=True)
            if redis:
                output = command("docker", "exec", redis[0], "redis-cli", "INFO", "stats")
                print(json.dumps({"timestamp": timestamp, "kind": "redis", "data": output}), flush=True)
            next_dependencies = now + args.dependency_interval
        time.sleep(args.interval)


if __name__ == "__main__":
    main()
