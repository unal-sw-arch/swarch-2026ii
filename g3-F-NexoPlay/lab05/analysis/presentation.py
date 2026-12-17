"""Presentación de resultados del notebook sin identificadores de revisiones."""
import re
import pandas as pd
from IPython.display import Markdown, display as _display

# Presentación del notebook: omitir identificadores de revisiones en las salidas.
def _revision_field(name):
    return bool(re.search(r"(?:^|_)commit(?:_|$)", str(name), re.IGNORECASE)) or str(name) == "feature_head"

def _presentation_text(text):
    text = re.sub(r"(?<![0-9a-fA-F])[0-9a-fA-F]{40}(?![0-9a-fA-F])", "", text)
    text = re.sub(r"\s*\([^\n)]*(?:\bPDF\b|\bpp?\.\s*\d|\bpáginas?\s+\d)[^\n)]*\)", "", text)
    text = re.sub(r",?\s*(?:\bpp?\.\s*|\bpáginas?\s+)\d+(?:\s*[–—-]\s*\d+)?", "", text)
    lines = [line for line in text.splitlines() if not (
        line.startswith("Fuente: Lab_05_") or "Enunciado de referencia:" in line)]
    text = "\n".join(lines)
    replacements = {
        "## Alineación con el enunciado del laboratorio 5": "## Escenario y resultados",
        "### Tabla de resultados requerida": "### Tabla de resultados",
        "### Evidencia para README, PDF y PR": "### Evidencia del análisis",
        "El PDF solicita": "El protocolo contempla",
        "Metas propuestas para NexoPlay; el ejemplo de búsquedas del PDF no es un criterio universal.": "Metas propuestas para NexoPlay.",
    }
    for old, new in replacements.items():
        text = text.replace(old, new)
    return text

def _presentation(value):
    if isinstance(value, pd.DataFrame):
        table = value.loc[:, [not _revision_field(column) for column in value.columns]].copy()
        for column in table.select_dtypes(include=["object", "string"]).columns:
            table[column] = table[column].map(_presentation)
        return table
    if isinstance(value, pd.Series):
        return value.loc[[not _revision_field(index) for index in value.index]].map(_presentation)
    if isinstance(value, dict):
        return {key: _presentation(item) for key, item in value.items() if not _revision_field(key)}
    if isinstance(value, list):
        return [_presentation(item) for item in value]
    if isinstance(value, tuple):
        return tuple(_presentation(item) for item in value)
    if isinstance(value, Markdown):
        return Markdown(_presentation_text(value.data))
    if isinstance(value, str):
        return _presentation_text(value)
    return value

def display(*values, **kwargs):
    return _display(*[_presentation(value) for value in values], **kwargs)
