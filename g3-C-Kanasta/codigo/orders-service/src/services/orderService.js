const { ObjectId } = require("mongodb");
const catalog = require("../catalogClient");
const publisher = require("../publisher");
const helpers = require("./helpers");
const cartService = require("./cartService");
const orderRepository = require("../repositories/orderRepository");

const { withSubtotals, total, isEstimated, checkQuantity, toOrder } = helpers;
const STATUSES = ["PENDING", "SHIPPED", "DELIVERED", "CANCELLED"];

function requireUser(context) {
  if (!context.user) throw new Error("Debes iniciar sesión");
  return context.user;
}

function requireAdmin(context) {
  const user = requireUser(context);
  if (user.role !== "ADMIN") throw new Error("Solo el administrador puede hacer esto");
  return user;
}

async function myOrders(args, context) {
  const user = requireUser(context);
  const docs = await orderRepository.findOrdersByUser(user.id);
  return docs.map(toOrder);
}

async function order({ id }, context) {
  const user = requireUser(context);
  const doc = await orderRepository.findOrderById(id);
  if (!doc || (doc.userId !== user.id && user.role !== "ADMIN")) return null;
  return toOrder(doc);
}

async function allOrders({ status }, context) {
  requireAdmin(context);
  const docs = await orderRepository.findAllOrders(status);
  return docs.map(toOrder);
}

async function placeOrder({ cartId, phone, address, notes }, context) {
  const user = requireUser(context);
  if (!phone.trim() || !address.trim()) throw new Error("Por favor escribe el teléfono y la dirección de entrega");

  const { items } = await cartService.loadCart(cartId);
  if (items.length === 0) throw new Error("El carrito está vacío");

  const orderItems = [];
  for (const item of items) {
    const product = await catalog.getProduct(item.productId);
    checkQuantity(product, item.quantity);
    orderItems.push({ productId: product.id, name: product.name, price: product.price, unit: product.unit, quantity: item.quantity });
  }

  const reserved = [];
  try {
    for (const item of orderItems) {
      await catalog.reserveStock(item.productId, item.quantity);
      reserved.push(item);
    }
  } catch (error) {
    for (const item of reserved) await catalog.releaseStock(item.productId, item.quantity);
    throw error;
  }

  const newOrder = {
    userId: user.id,
    customerName: user.name,
    email: user.email,
    phone: phone.trim(),
    address: address.trim(),
    notes: (notes || "").trim(),
    items: withSubtotals(orderItems),
    total: total(orderItems),
    estimated: isEstimated(orderItems),
    status: "PENDING",
    createdAt: new Date(),
  };
  const insertedId = await orderRepository.insertOrder(newOrder);
  await cartService.saveItems(cartId, []);
  const saved = toOrder({ ...newOrder, _id: insertedId });

  publisher.publish({
    type: "ORDER_PLACED",
    to: saved.email,
    name: saved.customerName,
    data: {
      orderId: saved.id.slice(-6).toUpperCase(),
      items: saved.items,
      total: saved.total,
      address: saved.address,
      phone: saved.phone,
      notes: saved.notes,
      estimated: saved.estimated,
    },
  });
  return saved;
}

async function updateOrderStatus({ orderId, status }, context) {
  requireAdmin(context);
  if (!STATUSES.includes(status)) throw new Error("Estado no válido");
  if (!ObjectId.isValid(orderId)) throw new Error("Pedido no encontrado");

  const current = await orderRepository.findOrderById(orderId);
  if (!current) throw new Error("Pedido no encontrado");
  if (current.status === status) return toOrder(current);
  if (current.status === "CANCELLED" || current.status === "DELIVERED") {
    throw new Error("Este pedido ya está cerrado y no se puede cambiar");
  }

  if (status === "CANCELLED") {
    for (const item of current.items) await catalog.releaseStock(item.productId, item.quantity);
  }

  const doc = await orderRepository.updateOrderStatus(orderId, status);
  return toOrder(doc);
}

module.exports = {
  cart: cartService.cart,
  myOrders,
  order,
  allOrders,
  addToCart: cartService.addToCart,
  updateCartItem: cartService.updateCartItem,
  removeFromCart: cartService.removeFromCart,
  placeOrder,
  updateOrderStatus,
};