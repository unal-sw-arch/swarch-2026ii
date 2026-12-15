"""Ejecutar un notebook de fase sin generar carga y guardar una copia local."""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import sys

import nbformat
from nbclient import NotebookClient
from jupyter_client import KernelManager


def execute(phase):
    base = Path(__file__).resolve().parents[1] / phase
    notebook = nbformat.read(base / "analisis_streaming.ipynb", as_version=4)
    nbformat.validate(notebook)
    manager = KernelManager(kernel_name="python3")
    manager.kernel_spec.argv[0] = sys.executable
    try:
        NotebookClient(notebook, km=manager, timeout=180, allow_errors=False,
            resources={"metadata": {"path": str(base)}}).execute()
    finally:
        if manager.has_kernel:
            manager.shutdown_kernel(now=True)
    folder = base / "results"
    folder.mkdir(exist_ok=True)
    target = folder / ("notebook-ejecutado-" + datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S-%fZ") + ".ipynb")
    nbformat.write(notebook, target)
    print(f"Notebook {phase} ejecutado completo: {target}")
    return target


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--phase", choices=["before", "after"], default="after")
    options = parser.parse_args()
    execute(options.phase)
