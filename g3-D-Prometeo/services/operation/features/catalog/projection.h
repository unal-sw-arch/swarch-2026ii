#pragma once
#include "features/orders/domain.h"
#include <string>
namespace operation {
// Idempotent catalog projection writer. The consumer owns parsing and acking;
// the repository only persists a validated product.
class CatalogProjection {
public:
    virtual ~CatalogProjection() = default;
    virtual void upsert(const CatalogProduct& product) = 0;
};
class PostgresCatalogProjection final : public CatalogProjection {
public:
    explicit PostgresCatalogProjection(std::string conninfo);
    void upsert(const CatalogProduct& product) override;
private:
    std::string conninfo_;
};
std::string hall_ids_literal(const std::vector<int>& hall_ids);
}  // namespace operation
