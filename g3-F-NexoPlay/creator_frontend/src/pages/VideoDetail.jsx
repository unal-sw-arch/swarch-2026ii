import { useEffect, useState } from "react";
import { Link, useLocation, useNavigate, useParams } from "react-router-dom";
import { deleteVideo, fetchVideo, updateVideo } from "../api";
import { useAuth } from "../useAuth";
import { FRONTEND_URL, STREAMING_URL } from "../config";
import { DeleteButton, Icon, MetadataFields, StatusBadge } from "../components";
import { formatDate, formatSize } from "../format";

function EditForm({ video, token, onSaved }) {
  const [values, setValues] = useState({
    title: video.title,
    description: video.description || "",
    category: video.category || "",
  });
  const [savedValues, setSavedValues] = useState(values);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const dirty = Object.keys(values).some(
    (key) => values[key] !== savedValues[key],
  );
  const save = async (event) => {
    event.preventDefault();
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const updated = await updateVideo(video.id, token, values);
      const normalized = {
        title: updated.title,
        description: updated.description || "",
        category: updated.category || "",
      };
      setValues(normalized);
      setSavedValues(normalized);
      setMessage("Los cambios se guardaron correctamente.");
      onSaved(updated);
    } catch (err) {
      setError(err.message);
    } finally {
      setBusy(false);
    }
  };
  return (
    <form className="content-card editor-form" onSubmit={save}>
      <div className="section-heading">
        <span className="step-number">
          <Icon name="video" size={18} />
        </span>
        <div>
          <h2>Detalles del video</h2>
          <p>Actualiza cómo se presenta tu contenido.</p>
        </div>
      </div>
      <MetadataFields
        values={values}
        onChange={(next) => {
          setValues(next);
          setMessage("");
        }}
        disabled={busy}
      />
      {error && (
        <p className="notice error" role="alert">
          {error}
        </p>
      )}
      {message && (
        <p className="notice success" role="status">
          {message}
        </p>
      )}
      <div className="form-actions">
        <span className="muted">
          {dirty ? "Tienes cambios sin guardar" : "Todo está guardado"}
        </span>
        <button
          className="button primary"
          disabled={busy || !dirty || !values.title.trim()}
        >
          {busy ? "Guardando…" : "Guardar cambios"}
        </button>
      </div>
    </form>
  );
}

function Detail({ id }) {
  const { token } = useAuth();
  const navigate = useNavigate();
  const location = useLocation();
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);
  useEffect(() => {
    const controller = new AbortController();
    let timeout;
    const load = async () => {
      try {
        const result = await fetchVideo(id, token, controller.signal);
        if (controller.signal.aborted) return;
        setData(result);
        setError("");
        if (["PENDING", "PROCESSING"].includes(result.metadata.status))
          timeout = setTimeout(load, 5000);
      } catch (err) {
        if (!controller.signal.aborted)
          setError(
            err.message === "Failed to fetch"
              ? "No se pudo consultar el video. Revisa la conexión e inténtalo de nuevo."
              : err.message,
          );
      }
    };
    load();
    return () => {
      controller.abort();
      clearTimeout(timeout);
    };
  }, [id, token, refresh]);
  const remove = async () => {
    await deleteVideo(id, token);
    navigate("/videos", { replace: true });
  };
  const metadata = data?.metadata;
  const active = ["PENDING", "PROCESSING"].includes(metadata?.status);
  return (
    <>
      <Link to="/videos" className="back-link">
        <Icon name="back" size={16} />
        Mis videos
      </Link>
      <div className="page-heading">
        <div>
          <span className="eyebrow">GESTIONA TU CONTENIDO</span>
          <h1>
            Tu video<span className="heading-dot">.</span>
          </h1>
          <p>Revisa su preparación y mantén sus detalles al día.</p>
        </div>
        {metadata?.status === "COMPLETED" && (
          <a
            className="button primary"
            href={`${FRONTEND_URL}/watch/${id}`}
            target="_blank"
            rel="noreferrer"
          >
            Ver en NexoPlay
            <Icon name="arrow" size={18} />
          </a>
        )}
      </div>
      {location.state?.uploaded && (
        <p className="notice success" role="status">
          Recibimos tu video. Puedes seguir su procesamiento desde esta página.
        </p>
      )}
      {error && (
        <div className="notice error" role="alert">
          {error}
          <button
            className="button text-button"
            onClick={() => setRefresh((value) => value + 1)}
          >
            Reintentar
          </button>
        </div>
      )}
      {!data && !error && (
        <div className="content-card loading-state" role="status">
          Cargando los detalles del video…
        </div>
      )}
      {metadata && (
        <div className="editor-grid">
          <div>
            <EditForm
              video={metadata}
              token={token}
              onSaved={(updated) =>
                setData((current) => ({ ...current, metadata: updated }))
              }
            />
            <section className="content-card danger-zone">
              <div>
                <h2>Eliminar video</h2>
                <p>El video y sus archivos se eliminarán permanentemente.</p>
              </div>
              <DeleteButton title={metadata.title} onDelete={remove} />
            </section>
          </div>
          <aside className="content-card video-summary">
            <div className="detail-thumbnail">
              {metadata.thumbnail_object_key &&
              metadata.status === "COMPLETED" ? (
                <img
                  src={`${STREAMING_URL}/videos/${id}/thumbnail`}
                  alt={`Miniatura de ${metadata.title}`}
                />
              ) : (
                <Icon name="video" size={48} />
              )}
            </div>
            <div className="summary-content">
              <StatusBadge status={metadata.status} />
              <h2>{metadata.title}</h2>
              {active && (
                <p className="muted" role="status">
                  {metadata.status === "PENDING"
                    ? "Tu video está en espera de procesamiento."
                    : "Estamos preparando tu video para reproducirlo."}{" "}
                  El estado se actualiza automáticamente.
                </p>
              )}
              {metadata.status === "FAILED" && (
                <p className="notice error">
                  No pudimos procesar este archivo. Puedes eliminarlo y cargar
                  una nueva versión.
                </p>
              )}
              <dl>
                <div>
                  <dt>Archivo original</dt>
                  <dd>{metadata.original_filename || "—"}</dd>
                </div>
                <div>
                  <dt>Fecha de carga</dt>
                  <dd>{formatDate(metadata.created_at)}</dd>
                </div>
                <div>
                  <dt>Tamaño</dt>
                  <dd>{formatSize(metadata.size_bytes)}</dd>
                </div>
                {data.processing && (
                  <div>
                    <dt>Intentos de procesamiento</dt>
                    <dd>
                      {data.processing.attempts} de{" "}
                      {data.processing.max_attempts}
                    </dd>
                  </div>
                )}
                {metadata.duration_seconds != null && (
                  <div>
                    <dt>Duración</dt>
                    <dd>
                      {Math.floor(Number(metadata.duration_seconds) / 60)}:
                      {String(
                        Math.floor(Number(metadata.duration_seconds) % 60),
                      ).padStart(2, "0")}
                    </dd>
                  </div>
                )}
              </dl>
            </div>
          </aside>
        </div>
      )}
    </>
  );
}

export default function VideoDetail() {
  const { id } = useParams();
  return <Detail key={id} id={id} />;
}
