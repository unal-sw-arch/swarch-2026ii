"""QA aislado del diseño unificado; fixtures sintéticos, sin carga real."""
import json
from pathlib import Path
import shutil
import sys

import nbformat
from nbclient import NotebookClient
from jupyter_client import KernelManager

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_analysis import AnalysisChecks, BASE, analysis


def main():
    fixture = AnalysisChecks()
    fixture.setUp()
    try:
        project = fixture.root / "SYNTHETIC_QA_PROJECT"
        common = project / "lab05/analysis"
        common.mkdir(parents=True)
        for name in ["analysis.py", "reporting.py", "capture_environment.py", "lab_requirements.py", "protocol.json", "presentation.py"]:
            shutil.copyfile(BASE / name, common / name)
        source_root = BASE.parents[1]
        for name in ["compose.yaml", "lab05/scripts/analyze_jtl.py"]:
            target = project / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source_root / name, target)
        runs = []
        for phase, identifier, epoch in [("before", "synthetic-before", 0), ("after", "synthetic-after", 1000000)]:
            base = project / "lab05" / phase
            (base / "data/raw").mkdir(parents=True)
            (base / "data/metadata").mkdir(parents=True)
            context = {"phase": phase, "branch": "main", "before_analysis_directory": "../before" if phase == "after" else None}
            (base / "analysis_context.json").write_text(json.dumps(context), encoding="utf-8")
            fixture.root = base
            run = fixture.full_run(identifier, phase, 200, epoch)
            run.manifest["resource_samples_file"] = "data/raw/" + identifier + "-resources.jsonl"
            records = [{"kind": "resources", "timestamp": (run.evidence["start"] + analysis.pd.Timedelta(seconds=value)).isoformat(),
                "containers": [{"Name": "SYNTHETIC_QA_streaming", "CPUPerc": "12.5%", "MemUsage": "128MiB / 2GiB"}]} for value in [0, 60, 120, 180, 240, 299]]
            (base / run.manifest["resource_samples_file"]).write_text("\n".join(json.dumps(record) for record in records) + "\n", encoding="utf-8")
            (base / "data/metadata/runs.json").write_text(json.dumps({"schema_version": "1.0", "runs": [run.manifest]}), encoding="utf-8")
            runs.append((base, run))
        hashes = {base / run.manifest["jtl_file"]: analysis.digest(base / run.manifest["jtl_file"]) for base, run in runs}
        for phase, expected_goals, expected_rows in [("before", 1, 4), ("after", 2, 8)]:
            base = project / "lab05" / phase
            notebook = nbformat.read(source_root / "lab05" / phase / "analisis_streaming.ipynb", as_version=4)
            notebook.cells[0].source = "# QA SINTÉTICO — NO ES UNA MEDICIÓN REAL\n\n" + notebook.cells[0].source
            manager = KernelManager(kernel_name="python3")
            manager.kernel_spec.argv[0] = sys.executable
            try:
                NotebookClient(notebook, km=manager, timeout=180, allow_errors=False,
                    resources={"metadata": {"path": str(base)}}).execute()
            finally:
                if manager.has_kernel:
                    manager.shutdown_kernel(now=True)
            output = next((base / "results").glob("analysis-*"))
            goals = analysis.pd.read_csv(output / "metas_200.csv")
            assert len(goals) == expected_goals and goals["status"].eq("cumple").all()
            assert len(analysis.pd.read_csv(output / "tabla_pdf.csv")) == expected_rows
            assert (output / "resumen.md").is_file()
            assert len(list((base / "figures").glob("analysis-*/*.png"))) == 6
        assert all(analysis.digest(path) == checksum for path, checksum in hashes.items())
        print("QA completo: before y after desde main, tablas, figuras y JTL inalterados.")
    finally:
        fixture.doCleanups()


if __name__ == "__main__":
    main()
