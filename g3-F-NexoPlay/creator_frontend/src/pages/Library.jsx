import { useEffect, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { fetchVideos } from "../api";
import { useAuth } from "../useAuth";
import { STREAMING_URL } from "../config";
import { Icon, StatusBadge } from "../components";
import { formatDate, formatSize, STATUS_LABELS } from "../format";

function Inventory({ query, status, cursor, onPage }) {
  const { token } = useAuth();
  const [data, setData] = useState(null);
  const [error, setError] = useState("");
  const [refresh, setRefresh] = useState(0);
  const [loading, setLoading] = useState(true);
  useEffect(() => {
    const controller = new AbortController();
    let timeout;
    const load = async () => {
      try {
        const page = await fetchVideos(token, {
          q: query,
          status,
          cursor,
          signal: controller.signal,
        });
        if (controller.signal.aborted) return;
        setData(page);
        setError("");
        if (
          page.items.some((video) =>
            ["PENDING", "PROCESSING"].includes(video.status),
          )
        )
          timeout = setTimeout(load, 8000);
      } catch (err) {
        if (!controller.signal.aborted)
          setError(
            err.message === "Failed to fetch"
              ? "No se pudieron consultar tus videos. Revisa la conexión e inténtalo de nuevo."
              : err.message,
          );
      } finally {
        if (!controller.signal.aborted) setLoading(false);
      }
    };
    load();
    return () => {
      controller.abort();
      clearTimeout(timeout);
    };
  }, [token, query, status, cursor, refresh]);
  return (
    <section className="content-card inventory" aria-label="Videos propios">
      <div className="card-heading">
        <div>
          <h2>Biblioteca de videos</h2>
          <p>Tu contenido, en un solo lugar.</p>
        </div>
        <button
          className="button text-button"
          disabled={loading}
          onClick={() => {
            setLoading(true);
            setRefresh((value) => value + 1);
          }}
        >
          <Icon name="refresh" size={16} />
          Actualizar
        </button>
      </div>
      {error && (
        <div className="notice error inventory-notice" role="alert">
          {error}
        </div>
      )}
      {loading && (
        <div className="loading-line" role="status">
          Consultando tus videos…
        </div>
      )}
      {data?.items.length > 0 && (
        <div className="table-scroll">
          <table>
            <thead>
              <tr>
                <th scope="col">Video</th>
                <th scope="col">Estado</th>
                <th scope="col">Fecha de carga</th>
                <th scope="col">Tamaño</th>
                <th scope="col">
                  <span className="sr-only">Acciones</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {data.items.map((video) => (
                <tr key={video.id}>
                  <td>
                    <Link className="video-cell" to={`/videos/${video.id}`}>
                      <div className="video-thumbnail">
                        {video.has_thumbnail && video.status === "COMPLETED" ? (
                          <img
                            src={`${STREAMING_URL}/videos/${video.id}/thumbnail`}
                            alt=""
                            loading="lazy"
                          />
                        ) : (
                          <Icon name="video" size={28} />
                        )}
                      </div>
                      <div className="video-cell-text">
                        <strong>{video.title}</strong>
                        <span>{video.category || "Sin categoría"}</span>
                      </div>
                    </Link>
                  </td>
                  <td>
                    <StatusBadge status={video.status} />
                  </td>
                  <td className="date-cell">{formatDate(video.created_at)}</td>
                  <td className="size-cell">{formatSize(video.size_bytes)}</td>
                  <td>
                    <Link
                      className="edit-link"
                      to={`/videos/${video.id}`}
                      aria-label={`Gestionar ${video.title}`}
                    >
                      Gestionar <span aria-hidden="true">→</span>
                    </Link>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {!loading && data?.items.length === 0 && (
        <div className="empty-state">
          <span className="empty-icon">
            <Icon name="video" size={32} />
          </span>
          <h3>
            {query || status || cursor
              ? "No hay videos con estos filtros"
              : "Tu primera historia empieza aquí"}
          </h3>
          <p>
            {query || status || cursor
              ? "Prueba otra búsqueda o vuelve al inicio de tu biblioteca."
              : "Sube un video y empieza a construir tu biblioteca."}
          </p>
          {query || status || cursor ? (
            <button
              className="button secondary"
              onClick={() => onPage(null, true)}
            >
              Ver todos mis videos
            </button>
          ) : (
            <Link to="/upload" className="button primary">
              <Icon name="plus" size={17} />
              Subir mi primer video
            </Link>
          )}
        </div>
      )}
      {data && (
        <div className="table-footer">
          <span>
            {data.items.length}{" "}
            {data.items.length === 1
              ? "video en esta página"
              : "videos en esta página"}
          </span>
          <div className="button-row">
            {cursor && (
              <button
                className="button secondary small"
                disabled={loading}
                onClick={() => onPage(null)}
              >
                Primera página
              </button>
            )}
            {data.nextCursor && (
              <button
                className="button secondary small"
                disabled={loading}
                onClick={() => onPage(data.nextCursor)}
              >
                Siguiente página →
              </button>
            )}
          </div>
        </div>
      )}
    </section>
  );
}

function Filters({ query, status, onFilter }) {
  const [search, setSearch] = useState(query);
  return (
    <form
      className="library-filters"
      role="search"
      onSubmit={(event) => {
        event.preventDefault();
        onFilter(search.trim(), status);
      }}
    >
      <label className="search-box">
        <span className="sr-only">Buscar por título</span>
        <Icon name="search" size={18} />
        <input
          type="search"
          maxLength={255}
          placeholder="Buscar en tus videos…"
          value={search}
          onChange={(event) => setSearch(event.target.value)}
        />
      </label>
      <button className="button secondary" type="submit">
        Buscar
      </button>
      <label className="status-filter">
        <span className="sr-only">Filtrar por estado</span>
        <select
          value={status}
          onChange={(event) => onFilter(search.trim(), event.target.value)}
        >
          <option value="">Todos los estados</option>
          {Object.entries(STATUS_LABELS).map(([value, label]) => (
            <option key={value} value={value}>
              {label}
            </option>
          ))}
        </select>
      </label>
      {(query || status) && (
        <button
          type="button"
          className="button text-button"
          onClick={() => onFilter("", "")}
        >
          Limpiar filtros
        </button>
      )}
    </form>
  );
}

export default function Library() {
  const [params, setParams] = useSearchParams();
  const query = params.get("q") || "";
  const status = params.get("status") || "";
  const cursor = params.get("cursor") || "";
  const filter = (q, state) =>
    setParams({ ...(q && { q }), ...(state && { status: state }) });
  const page = (next, reset = false) => {
    const updated = reset ? new URLSearchParams() : new URLSearchParams(params);
    if (next) updated.set("cursor", next);
    else updated.delete("cursor");
    setParams(updated);
  };
  return (
    <>
      <div className="page-heading">
        <div>
          <span className="eyebrow">TU CONTENIDO</span>
          <h1>
            Mis videos<span className="heading-dot">.</span>
          </h1>
          <p>Un lugar para crear, organizar y compartir tus ideas.</p>
        </div>
        <Link to="/upload" className="button primary">
          <Icon name="plus" size={19} />
          Subir video
        </Link>
      </div>
      <div className="library-banner">
        <span className="banner-icon">
          <Icon name="upload" size={23} />
        </span>
        <div>
          <strong>De una idea a la pantalla.</strong>
          <p>Sube tu contenido y sigue su preparación desde aquí.</p>
        </div>
        <span className="banner-decoration" aria-hidden="true">
          ✦
        </span>
      </div>
      <Filters
        key={`${query}|${status}`}
        query={query}
        status={status}
        onFilter={filter}
      />
      <Inventory
        key={`${query}|${status}|${cursor}`}
        query={query}
        status={status}
        cursor={cursor}
        onPage={page}
      />
      <p className="library-note">
        <span className="live-dot" />
        Los videos pendientes o en proceso se actualizan automáticamente.
      </p>
    </>
  );
}
