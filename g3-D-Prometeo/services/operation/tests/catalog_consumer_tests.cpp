#include "features/catalog/amqp_consumer.h"
#include "features/catalog/domain.h"
#include <atomic>
#include <deque>
#include <iostream>
#include <latch>
#include <mutex>
using namespace operation;
namespace {
void check_at(bool condition, int line) {
    if (!condition) throw std::runtime_error("assertion failed at line " +
        std::to_string(line));
}
#define check(condition) check_at(condition, __LINE__)
const std::string valid_body = R"({
  "kind":"product.upserted","productId":5,
  "product":{"id":5,"name":"Café","value":3500,"active":true,
    "menuId":1,"categoryId":2,"hallIds":[1,2],
    "description":"Caliente","categoryName":"Bebidas › Calientes",
    "categorySpecial":true,"ingredients":[{"id":3,"name":"Leche"},
      {"id":1,"name":"Café"}]},
  "occurredAt":"2026-11-26T12:00:00Z"})";
class FakeProjection final : public CatalogProjection {
public:
    void upsert(const CatalogProduct& product) override {
        std::lock_guard lock(mutex_);
        products_.push_back(product);
        if (on_upsert_) on_upsert_->count_down();
    }
    std::vector<CatalogProduct> products() {
        std::lock_guard lock(mutex_);
        return products_;
    }
    std::latch* on_upsert_ = nullptr;
private:
    std::mutex mutex_;
    std::vector<CatalogProduct> products_;
};
class FakeLink final : public CatalogLink {
public:
    FakeLink(std::deque<std::string> bodies, std::latch& acked)
        : bodies_(std::move(bodies)), acked_(acked) {}
    std::optional<CatalogDelivery> poll(const timeval&) override {
        if (bodies_.empty()) return std::nullopt;
        auto body = std::move(bodies_.front());
        bodies_.pop_front();
        return CatalogDelivery{std::move(body), ++tag_};
    }
    void acknowledge(std::uint64_t tag) override {
        check(tag == tag_);
        acked_.count_down();
    }
private:
    std::deque<std::string> bodies_;
    std::latch& acked_;
    std::uint64_t tag_ = 0;
};
}  // namespace
int main() {
    try {
        auto product = parse_product_upserted(valid_body);
        check(product.has_value());
        check(product->id == 5 && product->name == "Café" && product->value == 3500);
        check(product->active && product->menu_id == 1 && product->category_id == 2);
        check(product->hall_ids == std::vector<int>({1, 2}));
        check(product->description == std::optional<std::string>("Caliente") &&
            product->category_name == "Bebidas › Calientes" &&
            product->category_special);
        check(product->ingredients.size() == 2 &&
            product->ingredients[0].id == 1 && product->ingredients[0].name == "Café" &&
            product->ingredients[1].id == 3 && product->ingredients[1].name == "Leche");
        // An event from an older producer is accepted with the documented
        // defaults instead of poisoning the queue.
        auto legacy = parse_product_upserted(R"({
          "kind":"product.upserted","productId":6,
          "product":{"id":6,"name":"Antiguo","value":1,"active":true,
            "menuId":1,"categoryId":1,"hallIds":[]},
          "occurredAt":"2026-11-26T12:00:00Z"})");
        check(legacy.has_value() && !legacy->description &&
            legacy->category_name.empty() && !legacy->category_special &&
            legacy->ingredients.empty());
        for (const auto& body : {
                 R"({})",
                 R"({"kind":"product.deleted","productId":5,"product":{"id":5,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[]},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":6,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[]},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":-1,"active":true,"menuId":1,"categoryId":1,"hallIds":[]},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[1,1]},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":1,"active":1,"menuId":1,"categoryId":1,"hallIds":[]},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[],"categoryName":""},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[],"categorySpecial":1},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[],"ingredients":[{"id":1,"name":""}]},"occurredAt":"x"})",
                 R"({"kind":"product.upserted","productId":5,"product":{"id":5,"name":"x","value":1,"active":true,"menuId":1,"categoryId":1,"hallIds":[],"ingredients":[{"id":1,"name":"a"},{"id":1,"name":"b"}]},"occurredAt":"x"})",
                 "not json"}) {
            check(!parse_product_upserted(body).has_value());
        }

        // A valid message is persisted and acknowledged.
        {
            FakeProjection projection;
            std::latch upserted(1), acked(1);
            projection.on_upsert_ = &upserted;
            std::atomic<int> connections{0};
            CatalogConsumer consumer([&]() -> std::unique_ptr<CatalogLink> {
                ++connections;
                return std::make_unique<FakeLink>(
                    std::deque<std::string>{valid_body}, acked);
            }, [](std::stop_token, std::chrono::milliseconds) { return false; },
                projection);
            upserted.wait();
            acked.wait();
            auto products = projection.products();
            check(products.size() == 1 && products[0].id == 5);
            check(connections.load() == 1);
        }
        // A malformed message is acknowledged and discarded without upsert.
        {
            FakeProjection projection;
            std::latch acked(1);
            std::atomic<int> connections{0};
            CatalogConsumer consumer([&]() -> std::unique_ptr<CatalogLink> {
                ++connections;
                return std::make_unique<FakeLink>(
                    std::deque<std::string>{"{\"kind\":\"product.upserted\"}"}, acked);
            }, [](std::stop_token, std::chrono::milliseconds) { return false; },
                projection);
            acked.wait();
            check(projection.products().empty());
            check(connections.load() == 1);
        }
        // A failed connection is retried after the bounded backoff and the
        // next connection consumes normally.
        {
            FakeProjection projection;
            std::latch upserted(1), acked(1);
            projection.on_upsert_ = &upserted;
            std::atomic<int> attempts{0};
            std::mutex wait_mutex;
            std::vector<std::chrono::milliseconds> waits;
            CatalogConsumer consumer([&]() -> std::unique_ptr<CatalogLink> {
                if (++attempts == 1) throw std::runtime_error("broker down");
                return std::make_unique<FakeLink>(
                    std::deque<std::string>{valid_body}, acked);
            }, [&](std::stop_token, std::chrono::milliseconds delay) {
                std::lock_guard lock(wait_mutex);
                waits.push_back(delay);
                return true;
            }, projection);
            upserted.wait();
            acked.wait();
            std::lock_guard lock(wait_mutex);
            check(attempts.load() == 2);
            check(waits.size() == 1);
            check(waits[0] >= std::chrono::seconds(1) &&
                waits[0] <= std::chrono::seconds(30));
            check(projection.products().size() == 1);
        }
        std::cout << "catalog consumer passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
