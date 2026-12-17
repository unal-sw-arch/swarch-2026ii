import {
  Link,
  Navigate,
  NavLink,
  Outlet,
  Route,
  Routes,
  useLocation,
} from "react-router-dom";
import { useAuth } from "./useAuth";
import { FRONTEND_URL } from "./config";
import { Brand, Icon } from "./components";
import Login from "./pages/Login";
import Library from "./pages/Library";
import Upload from "./pages/Upload";
import VideoDetail from "./pages/VideoDetail";
import OAuthCallback from "./pages/OAuthCallback";

function Layout() {
  const { token, name, logout } = useAuth();
  const location = useLocation();
  if (!token)
    return (
      <Navigate
        to="/login"
        replace
        state={{ from: location.pathname + location.search }}
      />
    );
  return (
    <div className="studio-shell">
      <a href="#main-content" className="skip-link">
        Ir al contenido
      </a>
      <aside className="sidebar">
        <Link
          to="/videos"
          className="brand-link"
          aria-label="NexoPlay Studio, inicio"
        >
          <Brand />
        </Link>
        <p className="sidebar-label">TU ESPACIO DE CREACIÓN</p>
        <nav className="main-nav" aria-label="Principal">
          <NavLink to="/videos">
            <Icon name="grid" />
            Contenido
          </NavLink>
          <NavLink to="/upload">
            <Icon name="upload" />
            Subir video
          </NavLink>
        </nav>
        <div className="sidebar-tip">
          <span className="tip-symbol">✦</span>
          <strong>Tu próxima idea empieza aquí.</strong>
          <p>Comparte lo que sabes. Dale espacio a tu creatividad.</p>
        </div>
        <div className="sidebar-bottom">
          <a href={`${FRONTEND_URL}/catalog`}>
            <Icon name="arrow" />
            Volver a NexoPlay
          </a>
          <button onClick={logout}>
            <Icon name="logout" />
            Cerrar sesión
          </button>
        </div>
      </aside>
      <div className="workspace">
        <header className="topbar">
          <span>Portal de creadores</span>
          <span className="account">
            <span className="avatar">{name?.slice(0, 1).toUpperCase()}</span>
            <span>{name}</span>
          </span>
        </header>
        <main id="main-content" className="main-content" tabIndex={-1}>
          <Outlet />
        </main>
        <footer className="workspace-footer">
          <span>NexoPlay Studio</span>
          <span>Un espacio para tus ideas.</span>
        </footer>
      </div>
    </div>
  );
}

export default function App() {
  return (
    <Routes>
      <Route path="/login" element={<Login />} />
      <Route path="/oauth/callback" element={<OAuthCallback />} />
      <Route element={<Layout />}>
        <Route path="/videos" element={<Library />} />
        <Route path="/upload" element={<Upload />} />
        <Route path="/videos/:id" element={<VideoDetail />} />
        <Route path="*" element={<Navigate to="/videos" replace />} />
      </Route>
    </Routes>
  );
}
