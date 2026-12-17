import { useState } from "react";
import { Link, Navigate, useLocation } from "react-router-dom";
import { Brand, GoogleIcon, Icon } from "../components";
import { API_URL, FRONTEND_URL } from "../config";
import { useAuth } from "../useAuth";
import { OAUTH_DESTINATION_KEY, studioDestination } from "../oauth";

export default function Login() {
  const { token, expired, login } = useAuth();
  const location = useLocation();
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(() =>
    new URLSearchParams(location.search).get("error") === "google"
      ? "No se pudo iniciar sesión con Google. Inténtalo de nuevo."
      : "",
  );
  const [destination] = useState(() =>
    studioDestination(
      location.state?.from || sessionStorage.getItem(OAUTH_DESTINATION_KEY),
    ),
  );
  if (token) return <Navigate to={destination} replace />;
  const submit = async (event) => {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      await login(email.trim(), password);
      sessionStorage.removeItem(OAUTH_DESTINATION_KEY);
    } catch (err) {
      setError(
        err.message === "Failed to fetch"
          ? "No se pudo conectar con NexoPlay. Inténtalo de nuevo."
          : err.message,
      );
    } finally {
      setBusy(false);
    }
  };
  return (
    <div className="login-page">
      <section className="login-story">
        <Link to="/login" className="brand-link">
          <Brand />
        </Link>
        <div className="login-pitch">
          <span className="eyebrow">HECHO PARA CREADORES</span>
          <h1>
            Tus ideas merecen
            <br />
            su propia pantalla<span>.</span>
          </h1>
          <p>
            Publica, organiza y comparte tus videos.
            <br />
            Todo comienza en tu Studio.
          </p>
          <div className="story-art" aria-hidden="true">
            <div className="art-frame">
              <Icon name="video" size={68} />
              <span>Tu próxima gran historia</span>
            </div>
            <span className="art-spark">✦</span>
          </div>
        </div>
        <span className="login-signature">CREA. COMPARTE. CONECTA.</span>
      </section>
      <main className="login-panel">
        <a className="back-link" href={`${FRONTEND_URL}/catalog`}>
          <Icon name="back" size={17} />
          Volver a NexoPlay
        </a>
        <div className="login-form-wrap">
          <span className="eyebrow">BIENVENIDO A TU ESPACIO</span>
          <h2>Entra a Studio</h2>
          <p className="muted">
            Entra con tu cuenta de NexoPlay o continúa con Google.
          </p>
          {expired && (
            <p className="notice" role="status">
              Tu sesión venció. Inicia sesión para continuar.
            </p>
          )}
          <form onSubmit={submit} className="login-form">
            <fieldset disabled={busy}>
              <label>
                Correo electrónico
                <input
                  type="email"
                  autoComplete="username"
                  required
                  value={email}
                  onChange={(event) => setEmail(event.target.value)}
                  placeholder="tu@correo.com"
                />
              </label>
              <label>
                Contraseña
                <input
                  type="password"
                  autoComplete="current-password"
                  required
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                  placeholder="Tu contraseña"
                />
              </label>
              {error && (
                <p role="alert" className="notice error">
                  {error}
                </p>
              )}
              <button className="button primary login-submit" disabled={busy}>
                {busy ? "Iniciando sesión…" : "Entrar a Studio"}
                <Icon name="arrow" size={18} />
              </button>
            </fieldset>
          </form>
          <div className="login-divider">
            <span>o continúa con</span>
          </div>
          <a
            href={`${API_URL}/auth/google?client=studio`}
            className="button secondary google-login"
            aria-disabled={busy}
            onClick={(event) => {
              if (busy) {
                event.preventDefault();
                return;
              }
              sessionStorage.setItem(OAUTH_DESTINATION_KEY, destination);
            }}
          >
            <GoogleIcon />
            Continuar con Google
          </a>
          <p className="signup-note">
            ¿Aún no tienes cuenta?{" "}
            <a href={`${FRONTEND_URL}/register`}>Regístrate en NexoPlay</a>
          </p>
        </div>
        <p className="login-footnote">
          Tu cuenta de Google funciona tanto en NexoPlay como en Studio.
        </p>
      </main>
    </div>
  );
}
