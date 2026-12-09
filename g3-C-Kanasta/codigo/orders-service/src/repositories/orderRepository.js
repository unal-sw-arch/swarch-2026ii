const { ObjectId } = require("mongodb");
const db = require("../db");

async function findOrdersByUser(userId) {
  return db.orders().find({ userId }).sort({ createdAt: -1 }).toArray();
}

async function findOrderById(id) {
  if (!ObjectId.isValid(id)) return null;
  return db.orders().findOne({ _id: new ObjectId(id) });
}

async function findAllOrders(status) {
  const filter = status ? { status } : {};
  return db.orders().find(filter).sort({ createdAt: -1 }).toArray();
}

async function insertOrder(order) {
  const result = await db.orders().insertOne(order);
  return result.insertedId;
}

async function updateOrderStatus(orderId, status) {
  const current = await db.orders().findOne({ _id: new ObjectId(orderId) });
  if (!current) return null;
  if (current.status === status) return current;
  const doc = await db.orders().findOneAndUpdate(
    { _id: current._id },
    { $set: { status } },
    { returnDocument: "after" }
  );
  return doc;
}

async function clearCart(cartId) {
  await db.carts().updateOne({ _id: cartId }, { $set: { items: [], updatedAt: new Date() } }, { upsert: true });
}

module.exports = { findOrdersByUser, findOrderById, findAllOrders, insertOrder, updateOrderStatus, clearCart, ObjectId };