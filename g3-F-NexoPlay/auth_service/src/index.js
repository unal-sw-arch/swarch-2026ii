import express from "express";
import bcrypt from "bcrypt";
import jwt from "jsonwebtoken";
import pg from "pg";
import { createGoogleOAuthRouter } from "./googleOAuth.js";

const app = express();
app.use(express.json());
const pool = new pg.Pool({ connectionString: process.env.DATABASE_URL });

// `name` lets other services label user content (e.g. comments) without
// querying the users database. It is display data, not used for authorization.
const signToken = (user) =>
  jwt.sign(
    { sub: user.id, role: user.role, name: user.name },
    process.env.JWT_SECRET,
    { expiresIn: "1h" },
  );

app.use(
  "/auth/google",
  createGoogleOAuthRouter({ env: process.env, pool, signToken }),
);

app.post("/auth/register", async (req, res) => {
  const { email, name, password } = req.body;
  if (!email || !name || !password)
    return res.status(400).json({ error: "Missing fields" });
  const hash = await bcrypt.hash(password, 10);
  try {
    const { rows } = await pool.query(
      "INSERT INTO users (email, name, password_hash) VALUES ($1,$2,$3) RETURNING id, email, name, role",
      [email, name, hash],
    );
    res.status(201).json({ user: rows[0], token: signToken(rows[0]) });
  } catch (e) {
    if (e.code === "23505")
      return res.status(409).json({ error: "Email already registered" });
    res.status(500).json({ error: "Internal error" });
  }
});

app.post("/auth/login", async (req, res) => {
  const { email, password } = req.body;
  const { rows } = await pool.query("SELECT * FROM users WHERE email=$1", [
    email,
  ]);
  const user = rows[0];
  if (
    !user ||
    !user.password_hash ||
    !(await bcrypt.compare(password, user.password_hash))
  )
    return res.status(401).json({ error: "Invalid credentials" });
  res.json({ token: signToken(user) });
});

app.listen(8081, () => console.log("auth-service :8081"));
