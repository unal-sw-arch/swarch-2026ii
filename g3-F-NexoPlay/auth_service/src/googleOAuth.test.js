import test from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import express from "express";
import jwt from "jsonwebtoken";
import { createGoogleOAuthRouter } from "./googleOAuth.js";

const USER = {
  id: "00000000-0000-4000-8000-000000000001",
  name: "Google Creator",
  role: "user",
  google_sub: "google-test-subject",
};
const PROFILE = {
  sub: USER.google_sub,
  email: "creator@example.test",
  name: USER.name,
  email_verified: true,
};

async function fixture(
  t,
  {
    profile = PROFILE,
    existingUser = USER,
    googleFailure,
    env: overrides = {},
  } = {},
) {
  const env = {
    JWT_SECRET: "oauth-test-only-secret-at-least-32-characters",
    GOOGLE_CLIENT_ID: "test-client-id",
    GOOGLE_CLIENT_SECRET: "test-client-secret",
    GOOGLE_REDIRECT_URI: "http://localhost:6767/auth/google/callback",
    FRONTEND_URL: "http://localhost:8080",
    STUDIO_URL: "http://localhost:8083",
    ...overrides,
  };
  const queries = [];
  const googleCalls = [];
  let currentTime = Date.now();
  const pool = {
    query: async (sql, args) => {
      queries.push({ sql, args });
      return {
        rows: sql.startsWith("SELECT")
          ? existingUser
            ? [existingUser]
            : []
          : [USER],
      };
    },
  };
  const fetchImpl = async (url, options) => {
    googleCalls.push({ url, options });
    if (googleFailure === "network") throw new Error("Google unreachable");
    const tokenRequest = url.endsWith("/token");
    return {
      ok: googleFailure !== (tokenRequest ? "token" : "profile"),
      json: async () =>
        tokenRequest ? { access_token: "google-test-access-token" } : profile,
    };
  };
  const app = express();
  app.use(
    "/auth/google",
    createGoogleOAuthRouter({
      env,
      pool,
      fetchImpl,
      now: () => currentTime,
      signToken: (user) =>
        jwt.sign(
          { sub: user.id, name: user.name, role: user.role },
          env.JWT_SECRET,
          { expiresIn: "1h" },
        ),
    }),
  );
  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(
    () =>
      new Promise((resolve) => {
        server.close(resolve);
        server.closeAllConnections();
      }),
  );
  const base = `http://127.0.0.1:${server.address().port}`;
  const start = async (client = "studio") => {
    const response = await fetch(
      `${base}/auth/google${client === null ? "" : `?client=${encodeURIComponent(client)}`}`,
      { redirect: "manual" },
    );
    const cookie = response.headers.getSetCookie()[0]?.split(";")[0];
    const state = new URL(
      response.headers.get("location"),
      base,
    ).searchParams.get("state");
    return { response, cookie, state };
  };
  const callback = (state, cookie, params = {}) =>
    fetch(
      `${base}/auth/google/callback?${new URLSearchParams({ code: "google-test-authorization-code", state, ...params })}`,
      {
        headers: cookie ? { Cookie: cookie } : {},
        redirect: "manual",
      },
    );
  return {
    base,
    env,
    start,
    callback,
    queries,
    googleCalls,
    advance: (ms) => {
      currentTime += ms;
    },
  };
}

for (const client of ["studio", "viewer", null]) {
  test(`Google login returns to the originating application (${client ?? "default viewer"})`, async (t) => {
    const flow = await fixture(t);
    const { response, cookie, state } = await flow.start(client);
    assert.equal(response.status, 302);
    const authorization = new URL(response.headers.get("location"));
    assert.equal(authorization.origin, "https://accounts.google.com");
    assert.equal(
      authorization.searchParams.get("redirect_uri"),
      flow.env.GOOGLE_REDIRECT_URI,
    );
    assert.equal(authorization.searchParams.get("response_type"), "code");
    assert.match(state, /^[a-f0-9]{64}$/);
    assert.match(response.headers.getSetCookie()[0], /HttpOnly/);
    assert.match(response.headers.getSetCookie()[0], /SameSite=Lax/);
    assert.match(response.headers.getSetCookie()[0], /Path=\/auth\/google/);
    const result = await flow.callback(state, cookie, {
      client: "https://attacker.test",
    });
    const destination = new URL(result.headers.get("location"));
    assert.equal(
      destination.origin,
      client === "studio" ? flow.env.STUDIO_URL : flow.env.FRONTEND_URL,
    );
    assert.equal(destination.pathname, "/oauth/callback");
    const token = new URLSearchParams(destination.hash.slice(1)).get("token");
    assert.equal(jwt.verify(token, flow.env.JWT_SECRET).sub, USER.id);
    assert.equal(result.headers.get("cache-control"), "no-store");
    assert.match(result.headers.getSetCookie()[0], /Expires=Thu, 01 Jan 1970/);
    assert.equal(
      flow.googleCalls[0].options.body.get("redirect_uri"),
      flow.env.GOOGLE_REDIRECT_URI,
    );
    assert.equal(
      flow.googleCalls[1].options.headers.Authorization,
      "Bearer google-test-access-token",
    );
    assert.equal(flow.queries.length, 1);
  });
}

test("a cancelled Studio authorization returns to Studio without exchanging tokens", async (t) => {
  const flow = await fixture(t);
  const { cookie, state } = await flow.start();
  const result = await flow.callback(state, cookie, { error: "access_denied" });
  assert.equal(
    result.headers.get("location"),
    `${flow.env.STUDIO_URL}/login?error=google`,
  );
  assert.equal(flow.googleCalls.length, 0);
});

for (const invalid of [
  "missing cookie",
  "forged cookie",
  "wrong state",
  "expired context",
  "missing code",
]) {
  test(`rejects ${invalid} before contacting Google or the database`, async (t) => {
    const flow = await fixture(t);
    let { cookie, state } = await flow.start();
    if (invalid === "missing cookie") cookie = null;
    if (invalid === "forged cookie") cookie += "tampered";
    if (invalid === "wrong state") state = "forged-state";
    if (invalid === "expired context") flow.advance(10 * 60 * 1000 + 1);
    const result = await flow.callback(
      state,
      cookie,
      invalid === "missing code" ? { code: "" } : {},
    );
    assert.equal(new URL(result.headers.get("location")).pathname, "/login");
    assert.equal(flow.googleCalls.length, 0);
    assert.equal(flow.queries.length, 0);
  });
}

for (const googleFailure of ["token", "profile", "network"]) {
  test(`Google ${googleFailure} failure returns to Studio without a session`, async (t) => {
    const flow = await fixture(t, { googleFailure });
    const { cookie, state } = await flow.start();
    const result = await flow.callback(state, cookie);
    assert.equal(
      result.headers.get("location"),
      `${flow.env.STUDIO_URL}/login?error=google`,
    );
    assert.equal(flow.queries.length, 0);
  });
}

test("unverified Google emails cannot create or link accounts", async (t) => {
  const flow = await fixture(t, {
    profile: { ...PROFILE, email_verified: false },
  });
  const { cookie, state } = await flow.start();
  assert.equal(
    (await flow.callback(state, cookie)).headers.get("location"),
    `${flow.env.STUDIO_URL}/login?error=google`,
  );
  assert.equal(flow.queries.length, 0);
});

test("new Google creators are saved through the shared accounts database", async (t) => {
  const flow = await fixture(t, { existingUser: null });
  const { cookie, state } = await flow.start();
  const result = await flow.callback(state, cookie);
  assert.equal(
    new URL(result.headers.get("location")).origin,
    flow.env.STUDIO_URL,
  );
  assert.match(flow.queries[1].sql, /^INSERT INTO users/);
  assert.deepEqual(flow.queries[1].args, [
    PROFILE.email,
    PROFILE.name,
    PROFILE.sub,
  ]);
});

test("existing password accounts can link their verified Google identity", async (t) => {
  const flow = await fixture(t, {
    existingUser: { ...USER, google_sub: null },
  });
  const { cookie, state } = await flow.start();
  await flow.callback(state, cookie);
  assert.match(flow.queries[1].sql, /^UPDATE users SET google_sub/);
  assert.deepEqual(flow.queries[1].args, [PROFILE.sub, USER.id]);
});

test("arbitrary return clients are rejected and HTTPS callbacks use secure cookies", async (t) => {
  const flow = await fixture(t, {
    env: {
      GOOGLE_REDIRECT_URI: "https://api.example.test/auth/google/callback",
      STUDIO_URL: "https://studio.example.test/",
    },
  });
  const rejected = await fetch(
    `${flow.base}/auth/google?client=https://attacker.test`,
    { redirect: "manual" },
  );
  assert.equal(rejected.status, 400);
  assert.equal(rejected.headers.get("location"), null);
  const { response, cookie, state } = await flow.start();
  assert.match(response.headers.getSetCookie()[0], /Secure/);
  assert.equal(
    new URL((await flow.callback(state, cookie)).headers.get("location"))
      .origin,
    "https://studio.example.test",
  );
});

test("an unconfigured provider returns a sign-in error to the selected application", async (t) => {
  const flow = await fixture(t, { env: { GOOGLE_CLIENT_ID: "" } });
  const { response } = await flow.start();
  assert.equal(
    response.headers.get("location"),
    `${flow.env.STUDIO_URL}/login?error=google`,
  );
  assert.equal(flow.googleCalls.length, 0);
});
