import { API_URL } from "./config";

function apiError(status, data) {
  if (status === 401)
    return new Error("Tu sesión venció. Inicia sesión de nuevo.");
  if (status === 429)
    return new Error(
      "Hay demasiadas solicitudes. Espera unos segundos e inténtalo de nuevo.",
    );
  const detail = Array.isArray(data?.detail)
    ? data.detail.map((issue) => issue.msg).join(", ")
    : data?.detail;
  return new Error(
    detail ||
      data?.error ||
      "No se pudo completar la solicitud. Inténtalo de nuevo.",
  );
}

export async function request(
  path,
  { token, method = "GET", body, signal } = {},
) {
  const response = await fetch(`${API_URL}${path}`, {
    method,
    signal,
    headers: {
      ...(token && { Authorization: `Bearer ${token}` }),
      ...(body && { "Content-Type": "application/json" }),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = await response.json().catch(() => null);
  if (!response.ok) {
    if (response.status === 401 && token)
      window.dispatchEvent(new Event("studio:unauthorized"));
    if (response.status === 401 && !token)
      throw new Error("El correo o la contraseña no son correctos.");
    throw apiError(response.status, data);
  }
  return data;
}

export function fetchVideos(token, { cursor, status, q, signal } = {}) {
  const params = new URLSearchParams({ limit: "20" });
  if (cursor) params.set("cursor", cursor);
  if (status) params.set("status", status);
  if (q) params.set("q", q);
  return request(`/api/videos?${params}`, { token, signal });
}

export const fetchVideo = (id, token, signal) =>
  request(`/api/videos/${encodeURIComponent(id)}`, { token, signal });
export const updateVideo = (id, token, body) =>
  request(`/api/videos/${encodeURIComponent(id)}/metadata`, {
    token,
    method: "PUT",
    body,
  });
export const deleteVideo = (id, token) =>
  request(`/api/videos/${encodeURIComponent(id)}`, { token, method: "DELETE" });

export function uploadVideo(
  token,
  { file, title, description, category, onProgress, signal },
) {
  return new Promise((resolve, reject) => {
    const form = new FormData();
    form.append("metadata", JSON.stringify({ title, description, category }));
    form.append("video", file);
    const xhr = new XMLHttpRequest();
    const abort = () => xhr.abort();
    xhr.open("POST", `${API_URL}/api/videos`);
    xhr.setRequestHeader("Authorization", `Bearer ${token}`);
    xhr.upload.onprogress = (event) => {
      if (event.lengthComputable)
        onProgress(Math.round((event.loaded / event.total) * 100));
    };
    xhr.onload = () => {
      let data;
      try {
        data = JSON.parse(xhr.responseText);
      } catch {
        data = null;
      }
      if (xhr.status >= 200 && xhr.status < 300) resolve(data);
      else {
        if (xhr.status === 401)
          window.dispatchEvent(new Event("studio:unauthorized"));
        reject(apiError(xhr.status, data));
      }
    };
    xhr.onerror = () =>
      reject(
        new Error(
          "No se pudo conectar. Revisa tu conexión antes de volver a enviar el archivo.",
        ),
      );
    xhr.onabort = () =>
      reject(new DOMException("Carga cancelada", "AbortError"));
    xhr.onloadend = () => signal?.removeEventListener("abort", abort);
    if (signal?.aborted) {
      reject(new DOMException("Carga cancelada", "AbortError"));
      return;
    }
    signal?.addEventListener("abort", abort, { once: true });
    xhr.send(form);
  });
}
