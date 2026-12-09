#pragma once
#include "features/orders/domain.h"
#include <optional>
#include <string>
namespace operation {
// Parses the closed `product.upserted` body. Invalid or inconsistent messages
// return nullopt so the consumer can acknowledge and discard them.
std::optional<CatalogProduct> parse_product_upserted(const std::string& body);
}  // namespace operation
