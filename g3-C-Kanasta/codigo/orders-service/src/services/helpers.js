const UNIT_NAMES = { unidad: "unidades", kg: "kg", litro: "litros" };

function subtotal(item) {
  return Math.round(item.price * item.quantity);
}

function withSubtotals(items) {
  return items.map((item) => ({ ...item, subtotal: subtotal(item) }));
}

function total(items) {
  return items.reduce((sum, item) => sum + subtotal(item), 0);
}

function isEstimated(items) {
  return items.some((item) => item.unit !== "unidad");
}

function checkQuantity(product, quantity) {
  if (!(quantity > 0)) throw new Error("La cantidad debe ser mayor que cero");
  if (product.unit === "unidad" && !Number.isInteger(quantity)) {
    throw new Error(`"${product.name}" se vende por unidades enteras`);
  }
  if (quantity > product.stock) {
    throw new Error(`Solo hay ${product.stock} ${UNIT_NAMES[product.unit]} disponibles de "${product.name}"`);
  }
}

function round(quantity) {
  return Math.round(quantity * 100) / 100;
}

function toOrder(doc) {
  return { notes: "", ...doc, id: doc._id.toString(), createdAt: doc.createdAt.toISOString() };
}

module.exports = { UNIT_NAMES, subtotal, withSubtotals, total, isEstimated, checkQuantity, round, toOrder };