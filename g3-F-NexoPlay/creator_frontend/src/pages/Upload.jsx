import { useEffect, useRef, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { uploadVideo } from "../api";
import { useAuth } from "../useAuth";
import { Icon, MetadataFields } from "../components";
import { formatSize } from "../format";

export default function Upload() {
  const { token } = useAuth();
  const navigate = useNavigate();
  const [values, setValues] = useState({
    title: "",
    description: "",
    category: "",
  });
  const [file, setFile] = useState(null);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState(0);
  const [error, setError] = useState("");
  const controller = useRef(null);
  useEffect(() => () => controller.current?.abort(), []);
  useEffect(() => {
    if (!busy) return;
    const warn = (event) => {
      event.preventDefault();
      event.returnValue = "";
    };
    window.addEventListener("beforeunload", warn);
    return () => window.removeEventListener("beforeunload", warn);
  }, [busy]);
  const selectFile = (selected) => {
    setError("");
    if (selected && !/\.(mp4|avi|mov)$/i.test(selected.name)) {
      setFile(null);
      setError("Selecciona un archivo MP4, AVI o MOV.");
      return;
    }
    if (selected?.size === 0) {
      setFile(null);
      setError("El archivo está vacío. Selecciona otro video.");
      return;
    }
    setFile(selected);
  };
  const submit = async (event) => {
    event.preventDefault();
    if (!file || !values.title.trim() || busy) return;
    setBusy(true);
    setProgress(0);
    setError("");
    controller.current = new AbortController();
    try {
      const result = await uploadVideo(token, {
        file,
        ...values,
        onProgress: setProgress,
        signal: controller.current.signal,
      });
      navigate(`/videos/${result.video_id}`, {
        replace: true,
        state: { uploaded: true },
      });
    } catch (err) {
      if (err.name !== "AbortError") setError(err.message);
    } finally {
      setBusy(false);
    }
  };
  return (
    <>
      <Link to="/videos" className="back-link">
        <Icon name="back" size={16} />
        Mis videos
      </Link>
      <div className="page-heading">
        <div>
          <span className="eyebrow">DALE VIDA A TU IDEA</span>
          <h1>
            Subir video<span className="heading-dot">.</span>
          </h1>
          <p>Elige un archivo y cuéntale a tu audiencia qué va a encontrar.</p>
        </div>
      </div>
      <div className="editor-grid">
        <form className="content-card editor-form" onSubmit={submit}>
          <div className="section-heading">
            <span className="step-number">01</span>
            <div>
              <h2>El archivo</h2>
              <p>Comienza con el video que quieres compartir.</p>
            </div>
          </div>
          <label className={`file-drop ${file ? "has-file" : ""}`}>
            <Icon name={file ? "video" : "upload"} size={36} />
            <strong>{file ? file.name : "Selecciona tu video"}</strong>
            <span>
              {file
                ? `${formatSize(file.size)} · Haz clic para cambiarlo`
                : "MP4, AVI o MOV"}
            </span>
            <input
              type="file"
              accept=".mp4,.avi,.mov,video/mp4,video/quicktime,video/x-msvideo"
              disabled={busy}
              onChange={(event) => selectFile(event.target.files?.[0] || null)}
              aria-label="Seleccionar archivo de video"
            />
          </label>
          <div className="section-heading metadata-heading">
            <span className="step-number">02</span>
            <div>
              <h2>Los detalles</h2>
              <p>Ayuda a que tu contenido encuentre su audiencia.</p>
            </div>
          </div>
          <MetadataFields
            values={values}
            onChange={setValues}
            disabled={busy}
          />
          {error && (
            <p className="notice error" role="alert">
              {error}
            </p>
          )}
          {busy && (
            <div className="upload-progress" role="status" aria-live="polite">
              <div>
                <strong>
                  {progress < 100
                    ? "Transfiriendo archivo"
                    : "Confirmando recepción"}
                </strong>
                <span>{progress}%</span>
              </div>
              <progress
                value={progress}
                max="100"
                aria-label="Progreso de transferencia"
              />
              <p>
                {progress < 100
                  ? "Mantén esta página abierta hasta finalizar la carga."
                  : "El archivo se transfirió. Estamos esperando la confirmación del servidor."}
              </p>
            </div>
          )}
          <div className="form-actions">
            <span className="muted">* Campo obligatorio</span>
            <button
              className="button primary"
              disabled={busy || !file || !values.title.trim()}
            >
              <Icon name="upload" size={18} />
              {busy ? "Enviando video…" : "Subir video"}
            </button>
          </div>
        </form>
        <aside className="editor-aside">
          <span className="aside-symbol">✦</span>
          <h2>Prepara tu próxima publicación.</h2>
          <p>
            Un buen título y una descripción clara ayudan a encontrar tu video.
          </p>
          <ol className="process-steps">
            <li>
              <strong>Carga</strong>
              <span>Envía el archivo y sus detalles.</span>
            </li>
            <li>
              <strong>Procesamiento</strong>
              <span>Preparamos el video para reproducirlo.</span>
            </li>
            <li>
              <strong>Disponible</strong>
              <span>Aparecerá en el catálogo de NexoPlay.</span>
            </li>
          </ol>
          <p className="aside-note">
            Al completar el procesamiento, tu video será público.
          </p>
        </aside>
      </div>
    </>
  );
}
