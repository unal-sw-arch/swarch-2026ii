import { useEffect, useRef } from "react";
import { useLocation, useNavigate } from "react-router-dom";
import { useAuth } from "../useAuth";
import { OAUTH_DESTINATION_KEY, studioDestination } from "../oauth";

export default function OAuthCallback() {
  const { setSession } = useAuth();
  const location = useLocation();
  const navigate = useNavigate();
  const handled = useRef(false);

  useEffect(() => {
    if (handled.current) return;
    handled.current = true;
    const pending = sessionStorage.getItem(OAUTH_DESTINATION_KEY);
    const destination = studioDestination(pending);
    const token = new URLSearchParams(location.hash.slice(1)).get("token");
    // Consume this callback once and remove the credential from browser history.
    window.history.replaceState(
      window.history.state,
      "",
      window.location.pathname + window.location.search,
    );
    sessionStorage.removeItem(OAUTH_DESTINATION_KEY);
    try {
      if (!pending || !token) throw new Error("Missing OAuth response");
      setSession(token);
      navigate(destination, { replace: true });
    } catch {
      navigate("/login?error=google", {
        replace: true,
        state: { from: destination },
      });
    }
  }, [location.hash, navigate, setSession]);

  return (
    <main className="login-page oauth-loading">
      <p role="status">Conectando tu cuenta con Studio…</p>
    </main>
  );
}
