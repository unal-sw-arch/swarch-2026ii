import { useEffect, useRef, useState } from "react";
import { STATUS_LABELS } from "./format";

export function Icon({ name, size = 20 }) {
  const paths = {
    grid: (
      <>
        <rect x="3" y="3" width="7" height="7" rx="1" />
        <rect x="14" y="3" width="7" height="7" rx="1" />
        <rect x="3" y="14" width="7" height="7" rx="1" />
        <rect x="14" y="14" width="7" height="7" rx="1" />
      </>
    ),
    upload: (
      <>
        <path d="M12 16V3m-5 5 5-5 5 5M4 16v5h16v-5" />
      </>
    ),
    arrow: <path d="M7 17 17 7M7 7h10v10" />,
    logout: (
      <>
        <path d="M9 4H4v16h5m5-12 4 4-4 4m-5-4h13" />
      </>
    ),
    search: (
      <>
        <circle cx="10" cy="10" r="6" />
        <path d="m15 15 5 5" />
      </>
    ),
    video: (
      <>
        <rect x="3" y="5" width="18" height="14" rx="3" />
        <path d="m10 9 5 3-5 3z" />
      </>
    ),
    plus: <path d="M12 5v14M5 12h14" />,
    back: <path d="m10 5-7 7 7 7M3 12h18" />,
    refresh: (
      <>
        <path d="M20 7v5h-5M4 17v-5h5" />
        <path d="M6 7a7 7 0 0 1 12-1l2 6M4 12l2 6a7 7 0 0 0 12-1" />
      </>
    ),
  };
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.7"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {paths[name] || paths.video}
    </svg>
  );
}

export function Brand() {
  return (
    <span className="brand">
      <span className="brand-mark">▶</span>
      <span>
        NexoPlay <span className="brand-studio">Studio</span>
      </span>
    </span>
  );
}

export function GoogleIcon() {
  return (
    <svg width="20" height="20" viewBox="0 0 48 48" aria-hidden="true">
      <path
        fill="#FFC107"
        d="M43.6 20.5H42V20H24v8h11.3C33.7 32.7 29.2 36 24 36c-6.6 0-12-5.4-12-12s5.4-12 12-12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 12.9 4 4 12.9 4 24s8.9 20 20 20 20-8.9 20-20c0-1.3-.1-2.4-.4-3.5Z"
      />
      <path
        fill="#FF3D00"
        d="m6.3 14.7 6.6 4.8C14.7 15.1 19 12 24 12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 16.3 4 9.7 8.3 6.3 14.7Z"
      />
      <path
        fill="#4CAF50"
        d="M24 44c5.2 0 9.9-2 13.4-5.2l-6.2-5.2A11.9 11.9 0 0 1 24 36c-5.2 0-9.6-3.3-11.3-8l-6.5 5C9.5 39.6 16.2 44 24 44Z"
      />
      <path
        fill="#1976D2"
        d="M43.6 20.5H42V20H24v8h11.3a12 12 0 0 1-4.1 5.6l6.2 5.2C37 39.2 44 34 44 24c0-1.3-.1-2.4-.4-3.5Z"
      />
    </svg>
  );
}

export function StatusBadge({ status }) {
  return (
    <span className={`status status-${status?.toLowerCase()}`}>
      <span className="status-dot" />
      {STATUS_LABELS[status] || "Consultando estado"}
    </span>
  );
}

export function MetadataFields({ values, onChange, disabled = false }) {
  const field = (event) =>
    onChange({ ...values, [event.target.name]: event.target.value });
  return (
    <fieldset disabled={disabled} className="metadata-fields">
      <label>
        Título <span className="required">*</span>
        <input
          name="title"
          required
          maxLength={255}
          value={values.title}
          onChange={field}
          placeholder="Dale un título a tu video"
        />
        <span className="field-hint">
          Un título claro ayuda a descubrir tu contenido.
        </span>
      </label>
      <label>
        Descripción
        <textarea
          name="description"
          rows={5}
          value={values.description}
          onChange={field}
          placeholder="Cuéntale a tu audiencia de qué trata"
        />
      </label>
      <label>
        Categoría
        <input
          name="category"
          maxLength={100}
          value={values.category}
          onChange={field}
          placeholder="Por ejemplo, tecnología o educación"
        />
      </label>
    </fieldset>
  );
}

export function DeleteButton({ title, onDelete }) {
  const dialog = useRef(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    const element = dialog.current;
    return () => element?.close();
  }, []);
  const confirm = async () => {
    setBusy(true);
    setError("");
    try {
      await onDelete();
      dialog.current?.close();
    } catch (err) {
      setError(err.message);
      setBusy(false);
    }
  };
  return (
    <>
      <button
        type="button"
        className="button danger-outline"
        onClick={() => {
          setError("");
          dialog.current.showModal();
        }}
      >
        Eliminar video
      </button>
      <dialog
        ref={dialog}
        aria-labelledby="delete-title"
        aria-describedby="delete-description"
        onCancel={(event) => {
          if (busy) event.preventDefault();
        }}
      >
        <div className="dialog-content">
          <span className="eyebrow">Eliminar contenido</span>
          <h2 id="delete-title">¿Eliminar este video?</h2>
          <p id="delete-description">
            “{title}” y sus archivos se eliminarán de forma permanente. Esta
            acción no se puede deshacer.
          </p>
          {error && (
            <p className="notice error" role="alert">
              {error}
            </p>
          )}
          <div className="button-row">
            <button
              autoFocus
              type="button"
              className="button secondary"
              disabled={busy}
              onClick={() => dialog.current.close()}
            >
              Cancelar
            </button>
            <button
              type="button"
              className="button danger"
              disabled={busy}
              onClick={confirm}
            >
              {busy ? "Eliminando…" : "Eliminar permanentemente"}
            </button>
          </div>
        </div>
      </dialog>
    </>
  );
}
