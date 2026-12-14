#!/usr/bin/env bash
# Runs a full purchase through the public entry points to show that the
# legitimate paths still work: web page, register, cart, order and email events.
# Run it while the system is running: ./seguridad/verificar-flujo.sh

API=${API:-http://localhost:8000}
WEB=${WEB:-http://localhost:8080}
EMAIL="prueba$(date +%s)@correo.com"
CART="carrito-$(date +%s)"

step() { printf "%-48s %s\n" "$1" "$2"; }

step "Página de la tienda (GET $WEB/)" "HTTP $(curl -s -o /dev/null -w '%{http_code}' $WEB/)"
step "Catálogo por el gateway (GET /api/catalog/products)" "HTTP $(curl -s -o /dev/null -w '%{http_code}' $API/api/catalog/products)"

register=$(curl -s -w '\n%{http_code}' -X POST $API/api/accounts/register -H 'Content-Type: application/json' \
  -d "{\"name\":\"Cliente de prueba\",\"email\":\"$EMAIL\",\"password\":\"clave123\",\"phone\":\"3001234567\",\"address\":\"Calle 1 # 2-3\"}")
TOKEN=$(echo "$register" | grep -o '"token":"[^"]*"' | cut -d '"' -f 4)
step "Crear cuenta (POST /api/accounts/register)" "HTTP $(echo "$register" | tail -1)"

graphql() {
  curl -s -X POST $API/graphql -H 'Content-Type: application/json' -H "Authorization: Bearer $TOKEN" -d "{\"query\":\"$1\"}"
}

cart=$(graphql "mutation { addToCart(cartId: \\\"$CART\\\", productId: 1, quantity: 1.5) { total estimated } }")
step "Agregar 1,5 kg de banano (GraphQL addToCart)" "$cart"

order=$(graphql "mutation { placeOrder(cartId: \\\"$CART\\\", phone: \\\"3001234567\\\", address: \\\"Calle 1 # 2-3\\\") { id status total } }")
step "Confirmar pedido (GraphQL placeOrder)" "$order"

sleep 3
ADMIN=$(curl -s -X POST $API/api/accounts/login -H 'Content-Type: application/json' \
  -d '{"email":"admin@tienda.com","password":"admin123"}' | grep -o '"token":"[^"]*"' | cut -d '"' -f 4)
events=$(curl -s $API/api/notifications/emails -H "Authorization: Bearer $ADMIN" \
  | grep -o "\"type\":\"[A-Z_]*\",\"to\":\"$EMAIL\"" | cut -d '"' -f 4 | tr '\n' ' ')
step "Correos procesados para $EMAIL (asíncrono)" "${events:-ninguno}"
