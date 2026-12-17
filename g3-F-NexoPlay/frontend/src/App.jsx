import { lazy, Suspense } from "react";
import { Navigate, Route, Routes, useLocation } from "react-router-dom";
import Navbar from "./components/Navbar";
import Footer from "./components/Footer";
import AuthPage from "./pages/AuthPage";
import Catalog from "./pages/Catalog";
import StudioRedirect from "./pages/StudioRedirect";
import OAuthCallback from "./pages/OAuthCallback";

// Lazy so hls.js only downloads when someone opens a video
const Watch = lazy(() => import("./pages/Watch"));

export default function App() {
  const onAuthPage = ["/login", "/register", "/oauth/callback"].includes(
    useLocation().pathname,
  );

  return (
    <div className="flex min-h-screen flex-col">
      {!onAuthPage && <Navbar />}
      {/* Pages fill the space between navbar and footer; *:w-full keeps
          their mx-auto containers full width inside the flex column */}
      <div className="flex flex-1 flex-col *:w-full">
        <Suspense>
          <Routes>
            {/* Public: anyone can browse and watch */}
            <Route path="/catalog" element={<Catalog />} />
            <Route path="/watch/:id" element={<Watch />} />
            <Route path="/login" element={<AuthPage mode="login" />} />
            <Route path="/register" element={<AuthPage mode="register" />} />
            <Route path="/oauth/callback" element={<OAuthCallback />} />
            {/* Creator workflows are deployed independently in Studio. */}
            <Route path="/upload" element={<StudioRedirect />} />
            <Route path="*" element={<Navigate to="/catalog" replace />} />
          </Routes>
        </Suspense>
      </div>
      {!onAuthPage && <Footer />}
    </div>
  );
}
