export const STATUS_LABELS = {
  PENDING: "Pendiente",
  PROCESSING: "Procesando",
  COMPLETED: "Disponible",
  FAILED: "Error de procesamiento",
};

export function formatDate(value) {
  return value
    ? new Intl.DateTimeFormat("es-CO", { dateStyle: "medium" }).format(
        new Date(value),
      )
    : "—";
}
export function formatSize(bytes) {
  if (bytes == null) return "—";
  return bytes >= 1024 ** 3
    ? `${(bytes / 1024 ** 3).toFixed(1)} GB`
    : `${(bytes / 1024 ** 2).toFixed(1)} MB`;
}
