"""Load the packaged model and run CPU inference without Qdrant or host files."""

import argparse
import json
import math
from pathlib import Path

from app.config import Settings
from app.inference import TextEmbeddingEngine, read_spec
from app.metadata import VideoMetadata


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", help="Model key; defaults to the image/environment selection")
    parser.add_argument("--model-root", type=Path, help="Defaults to EMBEDDING_MODEL_ROOT")
    args = parser.parse_args()
    settings = Settings.from_environment()
    spec = read_spec(args.model or settings.model_key)
    if settings.expected_model_version and settings.expected_model_version != spec.version:
        raise ValueError("EMBEDDING_MODEL_VERSION does not match the packaged model revision")
    engine = TextEmbeddingEngine(spec, args.model_root or settings.model_root, settings.cpu_threads)
    engine.load()
    result = engine.embed(VideoMetadata(title="Verificación del modelo de NexoPlay", category="Educación"))
    norm = math.hypot(*result.vector)
    if result.dimension != spec.dimension or not math.isclose(norm, 1.0, rel_tol=1e-5):
        raise ValueError("Packaged model returned an invalid embedding")
    print(json.dumps({
        "status": "ready", "embedding_model_version": result.embedding_model_version,
        "dimension": result.dimension, "vector_norm": norm,
    }))


if __name__ == "__main__":
    main()
