import { act, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { describe, expect, test, vi } from "vitest";
import { StrictMode } from "react";
import App from "../src/App";
import { AuthProvider } from "../src/auth";
import { OAUTH_DESTINATION_KEY } from "../src/oauth";

const KEY = "nexoplay.studio.token";
const ID = "00000000-0000-4000-8000-000000000001";
const video = {
  id: ID,
  title: "Mi video",
  description: "Una descripción",
  category: "Educación",
  status: "COMPLETED",
  created_at: "2026-12-01T00:00:00Z",
  size_bytes: 1048576,
};
const detail = (metadata = video) => ({
  video_id: ID,
  metadata,
  processing: { attempts: 1, max_attempts: 3 },
});
const json = (data, status = 200) => ({
  ok: status >= 200 && status < 300,
  status,
  json: async () => data,
});

function token(expiresIn = 3600) {
  // Display-only JWT payload; signature verification belongs to the API tests.
  const payload = btoa(
    unescape(
      encodeURIComponent(
        JSON.stringify({
          sub: ID,
          name: "José Creador",
          exp: Math.floor(Date.now() / 1000) + expiresIn,
        }),
      ),
    ),
  );
  return `header.${payload}.test-signature`;
}

function mount(path = "/videos", authenticated = true) {
  if (authenticated) localStorage.setItem(KEY, token());
  return render(
    <MemoryRouter initialEntries={[path]}>
      <AuthProvider>
        <App />
      </AuthProvider>
    </MemoryRouter>,
  );
}

describe("Studio Google OAuth", () => {
  test("starts OAuth in the shared gateway and saves the protected destination", async () => {
    const user = userEvent.setup();
    mount(`/videos/${ID}`, false);
    const link = await screen.findByRole("link", {
      name: "Continuar con Google",
    });
    expect(link.href).toBe("http://localhost:6767/auth/google?client=studio");
    // The full-page redirect belongs to the browser; inspect its destination and
    // exercise React's click handler without asking jsdom to navigate externally.
    link.addEventListener("click", (event) => event.preventDefault());
    await user.click(link);
    expect(sessionStorage.getItem(OAUTH_DESTINATION_KEY)).toBe(`/videos/${ID}`);
  });

  test("handles the OAuth callback once, clears the fragment and opens the requested video", async () => {
    const credential = token();
    sessionStorage.setItem(OAUTH_DESTINATION_KEY, `/videos/${ID}`);
    window.history.replaceState(
      null,
      "",
      `/oauth/callback#token=${credential}`,
    );
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(json(detail())));
    render(
      <StrictMode>
        <MemoryRouter initialEntries={[`/oauth/callback#token=${credential}`]}>
          <AuthProvider>
            <App />
          </AuthProvider>
        </MemoryRouter>
      </StrictMode>,
    );
    expect(await screen.findByDisplayValue("Mi video")).toBeTruthy();
    expect(screen.getByText("José Creador")).toBeTruthy();
    expect(localStorage.getItem(KEY)).toBe(credential);
    expect(sessionStorage.getItem(OAUTH_DESTINATION_KEY)).toBeNull();
    expect(window.location.hash).toBe("");
  });

  test("an external return destination falls back to the private library", async () => {
    sessionStorage.setItem(OAUTH_DESTINATION_KEY, "//attacker.example/videos");
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(json({ items: [], nextCursor: null })),
    );
    mount(`/oauth/callback#token=${token()}`, false);
    expect(
      await screen.findByText("Tu primera historia empieza aquí"),
    ).toBeTruthy();
  });

  for (const invalid of [
    "missing token",
    "expired token",
    "malformed token",
    "unsolicited callback",
  ]) {
    test(`rejects an OAuth response with ${invalid}`, async () => {
      if (invalid !== "unsolicited callback")
        sessionStorage.setItem(OAUTH_DESTINATION_KEY, "/upload");
      const credential =
        invalid === "missing token"
          ? ""
          : invalid === "expired token"
            ? token(-3600)
            : invalid === "malformed token"
              ? "broken"
              : token();
      mount(`/oauth/callback#token=${credential}`, false);
      expect((await screen.findByRole("alert")).textContent).toContain(
        "No se pudo iniciar sesión con Google",
      );
      expect(localStorage.getItem(KEY)).toBeNull();
      expect(sessionStorage.getItem(OAUTH_DESTINATION_KEY)).toBeNull();
    });
  }

  test("Google cancellation shows an error and keeps the destination for a retry", async () => {
    const user = userEvent.setup();
    sessionStorage.setItem(OAUTH_DESTINATION_KEY, "/upload");
    mount("/login?error=google", false);
    expect((await screen.findByRole("alert")).textContent).toContain(
      "No se pudo iniciar sesión con Google",
    );
    const link = screen.getByRole("link", { name: "Continuar con Google" });
    link.addEventListener("click", (event) => event.preventDefault());
    await user.click(link);
    expect(sessionStorage.getItem(OAUTH_DESTINATION_KEY)).toBe("/upload");
  });
});

describe("Studio creator workflows", () => {
  test("protects deep links, rejects invalid credentials and returns to the requested video after login", async () => {
    const user = userEvent.setup();
    const fetch = vi
      .fn()
      .mockResolvedValueOnce(json({ error: "Invalid credentials" }, 401))
      .mockResolvedValueOnce(json({ token: token() }))
      .mockResolvedValue(json(detail()));
    vi.stubGlobal("fetch", fetch);
    mount(`/videos/${ID}`, false);
    expect(
      await screen.findByRole("heading", { name: "Entra a Studio" }),
    ).toBeTruthy();
    await user.type(
      screen.getByLabelText("Correo electrónico"),
      "creator@example.test",
    );
    await user.type(screen.getByLabelText("Contraseña"), "test-password");
    await user.click(screen.getByRole("button", { name: "Entrar a Studio" }));
    expect((await screen.findByRole("alert")).textContent).toContain(
      "no son correctos",
    );
    expect(localStorage.getItem(KEY)).toBeNull();
    await user.click(screen.getByRole("button", { name: "Entrar a Studio" }));
    expect(await screen.findByDisplayValue("Mi video")).toBeTruthy();
    expect(screen.getByText("José Creador")).toBeTruthy();
    expect(fetch.mock.calls[0][1].body).toBe(
      JSON.stringify({
        email: "creator@example.test",
        password: "test-password",
      }),
    );
    expect(fetch.mock.calls.at(-1)[1].headers.Authorization).toBe(
      `Bearer ${localStorage.getItem(KEY)}`,
    );
  });

  test("paginates the private inventory and starts a new page when search or status changes", async () => {
    const user = userEvent.setup();
    const fetch = vi.fn(async (url) => {
      const params = new URL(url).searchParams;
      return json({
        items: [video],
        nextCursor:
          params.has("cursor") || params.has("q") || params.has("status")
            ? null
            : "next-page",
      });
    });
    vi.stubGlobal("fetch", fetch);
    mount();
    await screen.findByText("Mi video");
    await user.click(screen.getByRole("button", { name: /Siguiente página/ }));
    await waitFor(() =>
      expect(
        new URL(fetch.mock.calls.at(-1)[0]).searchParams.get("cursor"),
      ).toBe("next-page"),
    );
    await user.type(screen.getByRole("searchbox"), "arquitectura");
    await user.click(screen.getByRole("button", { name: "Buscar" }));
    await waitFor(() => {
      const params = new URL(fetch.mock.calls.at(-1)[0]).searchParams;
      expect(params.get("q")).toBe("arquitectura");
      expect(params.has("cursor")).toBe(false);
    });
    await user.selectOptions(screen.getByRole("combobox"), "FAILED");
    await waitFor(() =>
      expect(
        new URL(fetch.mock.calls.at(-1)[0]).searchParams.get("status"),
      ).toBe("FAILED"),
    );
    await user.click(screen.getByRole("button", { name: "Limpiar filtros" }));
    await waitFor(() =>
      expect(new URL(fetch.mock.calls.at(-1)[0]).searchParams.has("q")).toBe(
        false,
      ),
    );
  });

  test("saves metadata and requires confirmation before deleting a video", async () => {
    const user = userEvent.setup();
    const fetch = vi.fn(async (url, options) => {
      if (options.method === "PUT")
        return json({ ...video, ...JSON.parse(options.body) });
      if (options.method === "DELETE") return json(null, 204);
      if (new URL(url).pathname === "/api/videos")
        return json({ items: [], nextCursor: null });
      return json(detail());
    });
    vi.stubGlobal("fetch", fetch);
    mount(`/videos/${ID}`);
    const title = await screen.findByDisplayValue("Mi video");
    await user.clear(title);
    await user.type(title, "Mi título nuevo");
    await user.click(screen.getByRole("button", { name: "Guardar cambios" }));
    await screen.findByText("Los cambios se guardaron correctamente.");
    expect(
      JSON.parse(
        fetch.mock.calls.find(([, options]) => options.method === "PUT")[1]
          .body,
      ).title,
    ).toBe("Mi título nuevo");
    await user.click(screen.getByRole("button", { name: "Eliminar video" }));
    let dialog = screen.getByRole("dialog");
    await user.click(within(dialog).getByRole("button", { name: "Cancelar" }));
    expect(
      fetch.mock.calls.some(([, options]) => options.method === "DELETE"),
    ).toBe(false);
    await user.click(screen.getByRole("button", { name: "Eliminar video" }));
    dialog = screen.getByRole("dialog");
    await user.click(
      within(dialog).getByRole("button", { name: "Eliminar permanentemente" }),
    );
    await screen.findByText("Tu primera historia empieza aquí");
    expect(
      fetch.mock.calls.filter(([, options]) => options.method === "DELETE"),
    ).toHaveLength(1);
  });

  test("expires a rejected session and preserves the destination for the next login", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(json({ error: "Invalid token" }, 401)),
    );
    mount(`/videos/${ID}`);
    await screen.findByRole("heading", { name: "Entra a Studio" });
    expect(
      screen.getByText("Tu sesión venció. Inicia sesión para continuar."),
    ).toBeTruthy();
    expect(localStorage.getItem(KEY)).toBeNull();
  });

  test("recovers a failed inventory request using Actualizar", async () => {
    const user = userEvent.setup();
    const fetch = vi
      .fn()
      .mockRejectedValueOnce(new TypeError("Failed to fetch"))
      .mockResolvedValue(json({ items: [], nextCursor: null }));
    vi.stubGlobal("fetch", fetch);
    mount();
    await screen.findByRole("alert");
    await user.click(screen.getByRole("button", { name: "Actualizar" }));
    await screen.findByText("Tu primera historia empieza aquí");
    expect(screen.queryByRole("alert")).toBeNull();
  });

  test("shows upload transfer progress, sends multipart metadata and opens the processing detail", async () => {
    const user = userEvent.setup();
    const requests = [];
    class UploadRequest {
      upload = {};
      headers = {};
      open(method, url) {
        this.method = method;
        this.url = url;
      }
      setRequestHeader(key, value) {
        this.headers[key] = value;
      }
      send(body) {
        this.body = body;
        requests.push(this);
      }
      abort() {
        this.onabort?.();
        this.onloadend?.();
      }
    }
    vi.stubGlobal("XMLHttpRequest", UploadRequest);
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue(json(detail({ ...video, status: "PENDING" }))),
    );
    mount("/upload");
    await user.type(screen.getByLabelText(/Título/), "Una nueva historia");
    await user.upload(
      screen.getByLabelText("Seleccionar archivo de video"),
      new File(["video fixture"], "demo.mp4", { type: "video/mp4" }),
    );
    await user.click(screen.getByRole("button", { name: "Subir video" }));
    expect(requests).toHaveLength(1);
    const upload = requests[0];
    expect(upload.method).toBe("POST");
    expect(upload.headers.Authorization).toBe(
      `Bearer ${localStorage.getItem(KEY)}`,
    );
    expect(JSON.parse(upload.body.get("metadata")).title).toBe(
      "Una nueva historia",
    );
    expect(upload.body.get("video").name).toBe("demo.mp4");
    await act(async () =>
      upload.upload.onprogress({ lengthComputable: true, loaded: 1, total: 2 }),
    );
    expect(screen.getByRole("progressbar").value).toBe(50);
    await act(async () =>
      upload.upload.onprogress({ lengthComputable: true, loaded: 2, total: 2 }),
    );
    expect(screen.getByText("Confirmando recepción")).toBeTruthy();
    await act(async () => {
      upload.status = 201;
      upload.responseText = JSON.stringify({ video_id: ID });
      upload.onload();
      upload.onloadend?.();
    });
    await screen.findByText(
      "Recibimos tu video. Puedes seguir su procesamiento desde esta página.",
    );
    expect(await screen.findByText("Pendiente")).toBeTruthy();
  });

  test("rejects empty files before sending a request", async () => {
    const user = userEvent.setup();
    const fetch = vi.fn();
    vi.stubGlobal("fetch", fetch);
    mount("/upload");
    await user.upload(
      screen.getByLabelText("Seleccionar archivo de video"),
      new File([], "empty.mp4", { type: "video/mp4" }),
    );
    expect((await screen.findByRole("alert")).textContent).toContain("vacío");
    expect(screen.getByRole("button", { name: "Subir video" }).disabled).toBe(
      true,
    );
    expect(fetch).not.toHaveBeenCalled();
  });

  test("refreshes processing state and stops polling when the video becomes available", async () => {
    vi.useFakeTimers();
    const fetch = vi
      .fn()
      .mockResolvedValueOnce(json(detail({ ...video, status: "PROCESSING" })))
      .mockResolvedValue(json(detail()));
    vi.stubGlobal("fetch", fetch);
    await act(async () => {
      mount(`/videos/${ID}`);
    });
    expect(screen.getByText("Procesando")).toBeTruthy();
    await act(async () => {
      await vi.advanceTimersByTimeAsync(5000);
    });
    expect(screen.getByRole("link", { name: "Ver en NexoPlay" }).href).toBe(
      `http://localhost:8080/watch/${ID}`,
    );
    await act(async () => {
      await vi.advanceTimersByTimeAsync(15000);
    });
    expect(fetch).toHaveBeenCalledTimes(2);
  });
});
