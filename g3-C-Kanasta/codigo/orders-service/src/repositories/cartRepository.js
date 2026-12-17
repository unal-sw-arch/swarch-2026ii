const db = require("../db");

async function loadCart(cartId) {
  const cart = await db.carts().findOne({ _id: cartId });
  const items = cart ? cart.items : [];
  return { id: cartId, items, total: 0, estimated: false };
}

async function saveItems(cartId, items) {
  const clean = items.map(({ subtotal, ...item }) => item);
  await db.carts().updateOne({ _id: cartId }, { $set: { items: clean, updatedAt: new Date() } }, { upsert: true });
}

module.exports = { loadCart, saveItems };