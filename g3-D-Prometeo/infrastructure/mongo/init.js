// Creates the reports application user and the required indexes. This file is
// executed only when the named volume is empty, by the official Mongo image.
// No password is printed and the app user only gets readWrite on its database.
const database = process.env.REPORTS_MONGO_DATABASE;
const user = process.env.REPORTS_MONGO_USER;
const password = process.env.REPORTS_MONGO_PASSWORD;
if (!database || !user || !password) {
  throw new Error("missing REPORTS_MONGO_* initialization variables");
}
const target = db.getSiblingDB(database);
if (target.getUser(user) === null) {
  target.createUser({
    user: user,
    pwd: password,
    roles: [{ role: "readWrite", db: database }],
  });
}
target.sales.createIndex(
  { hallId: 1, closedAt: -1 },
  { name: "hall_closed" },
);
target.daily.createIndex(
  { hallId: 1, date: 1 },
  { name: "hall_date", unique: true },
);
