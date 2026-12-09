"""Validate private evidence, not server capacity; never expose offending values."""
import csv
import re

JTL_FIELDS = ["timeStamp", "elapsed", "label", "responseCode", "success",
              "grpThreads", "allThreads"]
PHASE_FIELDS = ["phase", "start_ms", "stable_start_ms", "end_ms", "drain_end_ms",
                "vu", "entered_ms", "exited_ms"]
EXPECTED = {"setup.login20": "200", "teardown.memory": "200",
            "load.create": "201", "load.batch": "200", "load.close": "200",
            "warmup.create": "201", "warmup.batch": "200", "warmup.close": "200"}
SAFE_ERRORS = {"CLIENT_TIMEOUT", "CLIENT_CANCELLED", "CLIENT_TLS_ERROR", "CLIENT_CONNECTION_ERROR",
               "CLIENT_CONTRACT_ERROR", "CLIENT_PREPARATION_ERROR"}


def number(value, minimum=0):
    text = str(value)
    if not re.fullmatch(r"[0-9]+", text) or not minimum <= int(text) <= 2**63 - 1:
        raise ValueError("INVALID_NUMERIC_FIELD")
    return int(text)


def records(path, fields):
    with path.open(encoding="utf-8", newline="") as source:
        reader = csv.DictReader(source, strict=True)
        if reader.fieldnames != fields:
            raise ValueError("INVALID_SCHEMA")
        for row in reader:
            if None in row or any(value is None for value in row.values()):
                raise ValueError("INVALID_ROW")
            yield row


def read_phases(path, *, users, warmup, rampup, duration):
    phases, participants = {}, {}
    for row in records(path, PHASE_FIELDS):
        name = row["phase"]
        if name in ("warmup", "load"):
            if name in phases or any(row[field] for field in PHASE_FIELDS[5:]):
                raise ValueError("INVALID_PHASE_ROW")
            phases[name] = {field: number(row[field], 1) for field in PHASE_FIELDS[1:5]}
        elif name in ("warmup.vu", "load.vu"):
            if any(row[field] for field in PHASE_FIELDS[1:5]):
                raise ValueError("INVALID_VU_ROW")
            key = (name[:-3], number(row["vu"]))
            if key in participants:
                raise ValueError("DUPLICATE_VU")
            participants[key] = (number(row["entered_ms"], 1), number(row["exited_ms"], 1))
        else:
            raise ValueError("INVALID_OR_INTERRUPTED_PHASE")
    required = {"load", "warmup"} if warmup else {"load"}
    if phases.keys() != required:
        raise ValueError("MISSING_PHASE")
    for name, phase in phases.items():
        start, stable, end, drain = (phase[field] for field in PHASE_FIELDS[1:5])
        seconds = warmup if name == "warmup" else duration - warmup
        ramp = 0 if name == "warmup" else rampup
        if stable != start + ramp * 1000 or end != start + seconds * 1000 or drain < end:
            raise ValueError("INCOHERENT_PHASE_TIMING")
        count = 1 if name == "warmup" else users
        keys = {(name, vu) for vu in range(count)}
        if {key for key in participants if key[0] == name} != keys:
            raise ValueError("MISSING_VU_READINESS")
        if any(not start <= participants[key][0] <= stable or
               not end <= participants[key][1] <= drain for key in keys):
            raise ValueError("INCOMPLETE_STABLE_READINESS")
    if warmup and phases["load"]["start_ms"] < phases["warmup"]["drain_end_ms"]:
        raise ValueError("OVERLAPPING_PHASES")
    return phases


def in_cohort(row, *, start, end):
    """Authorized start cohort: do NOT censor slow/error completions in drain."""
    return start <= number(row["timeStamp"], 1) < end


def analyse_results(path, metadata, *, users, warmup, rampup, duration):
    try:
        phases = read_phases(metadata, users=users, warmup=warmup,
                             rampup=rampup, duration=duration)
        counts = dict.fromkeys(EXPECTED, 0)
        errors = cohort = cohort_errors = completed_inside = 0
        load = phases["load"]
        for row in records(path, JTL_FIELDS):
            label, code = row["label"], row["responseCode"]
            if label not in EXPECTED or code == "GENERATOR_FATAL":
                raise ValueError("GENERATOR_FATAL_OR_UNKNOWN_SAMPLE")
            stamp = number(row["timeStamp"], 1)
            elapsed = number(row["elapsed"])
            group, total = number(row["grpThreads"], 1), number(row["allThreads"], 1)
            # At thread-group shutdown JMeter can report grpThreads=80 with
            # allThreads=79 for one final sample. Ordering is not an invariant;
            # only the configured concurrency ceiling matters.
            if max(group, total) > users or row["success"] not in ("true", "false"):
                raise ValueError("INVALID_SAMPLE")
            if code not in SAFE_ERRORS and not re.fullmatch(r"[1-5][0-9]{2}", code):
                raise ValueError("INVALID_RESPONSE_CODE")
            good = row["success"] == "true"
            if good and code != EXPECTED[label]:
                raise ValueError("INCONSISTENT_SUCCESS")
            counts[label] += 1
            errors += not good
            if label in ("setup.login20", "teardown.memory"):
                if not good:
                    raise ValueError("SETUP_OR_TEARDOWN_FAILED")
                continue
            phase = phases.get(label.split(".")[0])
            if phase is None or not phase["start_ms"] <= stamp or stamp + elapsed > phase["drain_end_ms"]:
                raise ValueError("SAMPLE_OUTSIDE_RECORDED_PHASE")
            if label.startswith("load."):
                if good and load["stable_start_ms"] <= stamp + elapsed < load["end_ms"]:
                    completed_inside += 1
                if in_cohort(row, start=load["stable_start_ms"], end=load["end_ms"]):
                    cohort += 1
                    cohort_errors += not good
        if (counts["setup.login20"] != 1 or counts["teardown.memory"] != 1 or
                counts["load.create"] == 0 or cohort == 0):
            raise ValueError("INCOMPLETE_RUN")
        for phase in ("warmup", "load"):
            if not counts[f"{phase}.close"] <= counts[f"{phase}.batch"] <= counts[f"{phase}.create"]:
                raise ValueError("INVALID_FLOW_COUNTS")
            if errors == 0 and not counts[f"{phase}.create"] == counts[f"{phase}.batch"] == counts[f"{phase}.close"]:
                raise ValueError("INCOMPLETE_CLEAN_FLOW")
        return {"valid": True, "errors": errors, "cohort": cohort,
                "cohort_errors": cohort_errors, "completed_inside": completed_inside,
                "stable_seconds": (load["end_ms"] - load["stable_start_ms"]) / 1000}
    except (OSError, ValueError, csv.Error):
        return {"valid": False, "errors": 0}


def result_ok(path, metadata, **timing):
    report = analyse_results(path, metadata, **timing)
    return report["valid"] and report["errors"] == 0
