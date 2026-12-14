const catalog = require("../catalogClient");
const helpers = require("./helpers");
const cartRepository = require("../repositories/cartRepository");

const { withSubtotals, total, isEstimated, checkQuantity, round } = helpers;

async function loadCart(cartId) {
  const { items: raw } = await cartRepository.loadCart(cartId);
  const items = withSubtotals(raw);
  return { id: cartId, items, total: total(items), estimated: isEstimated(items) };
}

async function saveItems(cartId, items) {
  const clean = items.map(({ subtotal, ...item }) => item);
  await cartRepository.saveItems(cartId, clean);
  return loadCart(cartId);
}

async function cart({ cartId }) {
  return loadCart(cartId);
}

async function addToCart({ cartId, productId, quantity }) {
  const product = await catalog.getProduct(productId);
  const { items } = await loadCart(cartId);
  const existing = items.find((item) => item.productId === productId);
  const newQuantity = round((existing ? existing.quantity : 0) + quantity);

  checkQuantity(product, quantity);
  checkQuantity(product, newQuantity);

  if (existing) {
    existing.quantity = newQuantity;
  } else {
    items.push({ productId, name: product.name, price: product.price, unit: product.unit, image: product.image, quantity: round(quantity) });
  }
  return saveItems(cartId, items);
}

async function updateCartItem({ cartId, productId, quantity }) {
  if (quantity <= 0) return removeFromCart({ cartId, productId });

  const product = await catalog.getProduct(productId);
  checkQuantity(product, quantity);

  const { items } = await loadCart(cartId);
  const item = items.find((i) => i.productId === productId);
  if (item) item.quantity = round(quantity);
  return saveItems(cartId, items);
}

async function removeFromCart({ cartId, productId }) {
  const { items } = await loadCart(cartId);
  return saveItems(cartId, items.filter((item) => item.productId !== productId));
}

module.exports = { cart, addToCart, updateCartItem, removeFromCart, loadCart, saveItems };