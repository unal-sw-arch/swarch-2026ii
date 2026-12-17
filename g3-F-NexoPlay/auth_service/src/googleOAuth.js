import cookieParser from "cookie-parser";
import crypto from "node:crypto";
import express from "express";

const COOKIE_NAME = "oauth_context";
const FLOW_LIFETIME_MS = 10 * 60 * 1000;

// Both applications share Google's registered callback. The selected application
// is bound to the random state in a signed, HttpOnly cookie, never a return URL.
export function createGoogleOAuthRouter({
  env,
  pool,
  signToken,
  fetchImpl = globalThis.fetch,
  now = Date.now,
}) {
  const router = express.Router();
  router.use(cookieParser(env.JWT_SECRET));
  const destinations = new Map([
    [
      "viewer",
      (env.FRONTEND_URL || "http://localhost:8080").replace(/\/+$/, ""),
    ],
    ["studio", (env.STUDIO_URL || "http://localhost:8083").replace(/\/+$/, "")],
  ]);
  const cookieOptions = {
    httpOnly: true,
    sameSite: "lax",
    secure: env.GOOGLE_REDIRECT_URI?.startsWith("https://") || false,
    path: "/auth/google",
  };
  const fail = (res, client) =>
    res.redirect(`${destinations.get(client)}/login?error=google`);

  router.get("/", (req, res) => {
    res.set("Cache-Control", "no-store");
    const client = req.query.client ?? "viewer";
    if (!destinations.has(client))
      return res.status(400).json({ error: "Unknown OAuth client" });
    if (
      !env.JWT_SECRET ||
      !env.GOOGLE_CLIENT_ID ||
      !env.GOOGLE_CLIENT_SECRET ||
      !env.GOOGLE_REDIRECT_URI
    ) {
      return fail(res, client);
    }
    const state = crypto.randomBytes(32).toString("hex");
    res.cookie(
      COOKIE_NAME,
      { state, client, expiresAt: now() + FLOW_LIFETIME_MS },
      {
        ...cookieOptions,
        signed: true,
        maxAge: FLOW_LIFETIME_MS,
      },
    );
    const params = new URLSearchParams({
      client_id: env.GOOGLE_CLIENT_ID,
      redirect_uri: env.GOOGLE_REDIRECT_URI,
      response_type: "code",
      scope: "openid email profile",
      state,
    });
    return res.redirect(
      `https://accounts.google.com/o/oauth2/v2/auth?${params}`,
    );
  });

  router.get("/callback", async (req, res) => {
    res.set("Cache-Control", "no-store");
    const context = req.signedCookies[COOKIE_NAME];
    const validContext =
      context &&
      typeof context === "object" &&
      destinations.has(context.client) &&
      typeof context.state === "string" &&
      typeof context.expiresAt === "number" &&
      context.expiresAt > now();
    const client = validContext ? context.client : "viewer";
    res.clearCookie(COOKIE_NAME, cookieOptions);
    const { code, state, error } = req.query;
    if (
      !validContext ||
      error ||
      typeof code !== "string" ||
      !code ||
      typeof state !== "string" ||
      state !== context.state
    ) {
      return fail(res, client);
    }

    try {
      const tokenRes = await fetchImpl("https://oauth2.googleapis.com/token", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          code,
          client_id: env.GOOGLE_CLIENT_ID,
          client_secret: env.GOOGLE_CLIENT_SECRET,
          redirect_uri: env.GOOGLE_REDIRECT_URI,
          grant_type: "authorization_code",
        }),
      });
      if (!tokenRes.ok) return fail(res, client);
      const { access_token } = await tokenRes.json();
      if (typeof access_token !== "string" || !access_token)
        return fail(res, client);

      const infoRes = await fetchImpl(
        "https://openidconnect.googleapis.com/v1/userinfo",
        {
          headers: { Authorization: `Bearer ${access_token}` },
        },
      );
      if (!infoRes.ok) return fail(res, client);
      const profile = await infoRes.json();
      if (
        profile.email_verified !== true ||
        typeof profile.email !== "string" ||
        !profile.email ||
        typeof profile.sub !== "string" ||
        !profile.sub
      )
        return fail(res, client);

      let { rows } = await pool.query(
        "SELECT * FROM users WHERE google_sub = $1 OR email = $2",
        [profile.sub, profile.email],
      );
      let user = rows[0];
      if (!user) {
        ({ rows } = await pool.query(
          "INSERT INTO users (email, name, provider, google_sub) VALUES ($1, $2, 'google', $3) RETURNING *",
          [profile.email, profile.name || profile.email, profile.sub],
        ));
        user = rows[0];
      } else if (!user.google_sub) {
        await pool.query("UPDATE users SET google_sub = $1 WHERE id = $2", [
          profile.sub,
          user.id,
        ]);
      }
      return res.redirect(
        `${destinations.get(client)}/oauth/callback#token=${signToken(user)}`,
      );
    } catch {
      // Do not log Google access tokens, authorization codes, or client secrets.
      return fail(res, client);
    }
  });
  return router;
}
