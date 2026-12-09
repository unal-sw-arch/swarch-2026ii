"""Revisión mecánica del README del Lab 5 antes del PR (apoyo a la revisión de P3).

Busca, fuera de los bloques de código:

- marcadores pendientes: ``[completar]`` y cualquier ``[texto]`` que no sea un
  enlace Markdown (por ejemplo ``[hash de la rama]``);
- celdas vacías en las tablas;
- enlaces e imágenes relativos que apuntan a archivos inexistentes o a anclas
  que no existen en el archivo de destino.

No sustituye la lectura completa: que los números del texto coincidan con la
tabla y los gráficos, y la checklist de la guía, se revisan a mano.

    python3 -B laboratory_05/environment/check_readme.py laboratory_05/README.md

Sale con código 1 si encuentra algún problema.
"""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys
import unicodedata
from urllib.parse import unquote

LINK = re.compile(r"!?\[([^\]]*)\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
PLACEHOLDER = re.compile(r"\[([^\]\n]+)\](?![(\[:])")
FENCE = re.compile(r"^\s*(```|~~~)")
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")


def strip_inline_code(line: str) -> str:
    return re.sub(r"`[^`]*`", lambda match: "x" * len(match.group()), line)


def prose_lines(text: str):
    """(número, línea) fuera de bloques de código cercados."""
    inside = False
    for number, line in enumerate(text.splitlines(), start=1):
        if FENCE.match(line):
            inside = not inside
            continue
        if not inside:
            yield number, line


def github_slug(heading: str) -> str:
    """Ancla al estilo de GitHub: minúsculas, sin puntuación, espacios a guiones."""
    text = re.sub(r"`|\*\*|__|\*|_(?=\w)", "", heading).strip().lower()
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    result = []
    for char in unicodedata.normalize("NFC", text):
        category = unicodedata.category(char)
        if char in " -":
            result.append("-" if char == " " else char)
        elif char == "_" or category[0] in "LN" or category == "Mn":
            result.append(char)
    return "".join(result)


def anchors(path: Path) -> set[str]:
    seen: dict[str, int] = {}
    result = set()
    for _, line in prose_lines(path.read_text(encoding="utf-8")):
        match = HEADING.match(line)
        if not match:
            continue
        slug = github_slug(match.group(2))
        count = seen.get(slug, 0)
        seen[slug] = count + 1
        result.add(slug if count == 0 else f"{slug}-{count}")
    return result


def table_cells(line: str):
    stripped = line.strip()
    if not stripped.startswith("|") or not stripped.endswith("|"):
        return None
    return [cell.strip() for cell in stripped[1:-1].split("|")]


def check(path: Path) -> list[str]:
    problems = []
    text = path.read_text(encoding="utf-8")
    anchor_cache: dict[Path, set[str]] = {}
    for number, line in prose_lines(text):
        visible = strip_inline_code(line)
        without_links = LINK.sub(lambda match: "x" * len(match.group()), visible)
        for match in PLACEHOLDER.finditer(without_links):
            problems.append(f"{path}:{number}: marcador pendiente {line[match.start():match.end()]}")
        cells = table_cells(visible)
        if cells and not all(re.fullmatch(r":?-{3,}:?", cell) for cell in cells):
            empty = [index + 1 for index, cell in enumerate(cells) if not cell]
            if empty:
                problems.append(f"{path}:{number}: celda(s) vacía(s) en las columnas {empty}")
        for match in LINK.finditer(visible):
            target = match.group(2)
            if re.match(r"^[a-z][a-z0-9+.-]*:", target, re.IGNORECASE):
                continue
            file_part, _, anchor = target.partition("#")
            destination = (path.parent / unquote(file_part)).resolve() if file_part else path
            if not destination.exists():
                problems.append(f"{path}:{number}: enlace roto {target}")
                continue
            if anchor and destination.suffix.lower() == ".md":
                known = anchor_cache.setdefault(destination, anchors(destination))
                if unquote(anchor).lower() not in known:
                    problems.append(f"{path}:{number}: ancla inexistente {target}")
    return problems


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("files", nargs="+", type=Path)
    args = parser.parse_args(argv)
    problems = []
    for path in args.files:
        problems += check(path)
    for problem in problems:
        print(problem)
    print(f"{len(problems)} problema(s) en {len(args.files)} archivo(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
