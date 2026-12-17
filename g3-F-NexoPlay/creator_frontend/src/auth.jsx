import { useCallback, useEffect, useState } from "react";
import { AuthContext } from "./useAuth";
import { request } from "./api";

const STORAGE_KEY = "nexoplay.studio.token";

function readIdentity(token) {
  try {
    const encoded = token
      .split(".")[1]
      .replaceAll("-", "+")
      .replaceAll("_", "/");
    const bytes = Uint8Array.from(
      atob(encoded.padEnd(Math.ceil(encoded.length / 4) * 4, "=")),
      (char) => char.charCodeAt(0),
    );
    const payload = JSON.parse(new TextDecoder().decode(bytes));
    if (
      !payload.sub ||
      typeof payload.exp !== "number" ||
      payload.exp * 1000 <= Date.now()
    )
      return null;
    return { name: payload.name || "Creador", expiresAt: payload.exp * 1000 };
  } catch {
    return null;
  }
}

export function AuthProvider({ children }) {
  const [token, setToken] = useState(() => {
    const saved = localStorage.getItem(STORAGE_KEY);
    return readIdentity(saved) ? saved : null;
  });
  const [expired, setExpired] = useState(false);
  const identity = readIdentity(token);
  const expiresAt = identity?.expiresAt;

  useEffect(() => {
    const expire = () => {
      localStorage.removeItem(STORAGE_KEY);
      setToken(null);
      setExpired(true);
    };
    const sync = (event) => {
      if (event.key === STORAGE_KEY)
        setToken(readIdentity(event.newValue) ? event.newValue : null);
    };
    const timer = expiresAt
      ? setTimeout(expire, Math.min(expiresAt - Date.now(), 2_147_483_647))
      : null;
    window.addEventListener("studio:unauthorized", expire);
    window.addEventListener("storage", sync);
    return () => {
      clearTimeout(timer);
      window.removeEventListener("studio:unauthorized", expire);
      window.removeEventListener("storage", sync);
    };
  }, [expiresAt]);

  const setSession = useCallback((newToken) => {
    if (!readIdentity(newToken))
      throw new Error("No se pudo iniciar la sesión. Inténtalo de nuevo.");
    localStorage.setItem(STORAGE_KEY, newToken);
    setToken(newToken);
    setExpired(false);
  }, []);

  const login = async (email, password) => {
    const data = await request("/auth/login", {
      method: "POST",
      body: { email, password },
    });
    setSession(data.token);
  };
  const logout = () => {
    localStorage.removeItem(STORAGE_KEY);
    setToken(null);
    setExpired(false);
  };
  return (
    <AuthContext.Provider
      value={{
        token: identity ? token : null,
        name: identity?.name,
        expired,
        login,
        setSession,
        logout,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}
