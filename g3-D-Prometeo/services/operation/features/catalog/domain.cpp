#include "domain.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <set>
namespace operation {
namespace {
bool positive_integer(const Json::Value& value, long long& parsed) {
    if ((value.type() != Json::intValue && value.type() != Json::uintValue) ||
        !value.isInt64())
        return false;
    parsed = value.asInt64();
    return parsed > 0 && parsed <= 2147483647;
}
std::optional<CatalogProduct> parse_product(const Json::Value& value, int expected_id) {
    if (!value.isObject()) return std::nullopt;
    if (!value["name"].isString() || value["name"].asString().empty() ||
        value["name"].asString().size() > 200 ||
        value["name"].asString().find('\0') != std::string::npos)
        return std::nullopt;
    if (!value["value"].isInt64() || value["value"].asInt64() < 0) return std::nullopt;
    if (!value["active"].isBool()) return std::nullopt;
    long long id = 0, menu_id = 0, category_id = 0;
    if (!positive_integer(value["id"], id) || id != expected_id) return std::nullopt;
    if (!positive_integer(value["menuId"], menu_id)) return std::nullopt;
    if (!positive_integer(value["categoryId"], category_id)) return std::nullopt;
    if (!value["hallIds"].isArray()) return std::nullopt;
    std::vector<int> hall_ids;
    std::set<int> seen;
    for (const auto& hall : value["hallIds"]) {
        long long parsed = 0;
        if (!positive_integer(hall, parsed)) return std::nullopt;
        if (!seen.insert(static_cast<int>(parsed)).second) return std::nullopt;
        hall_ids.push_back(static_cast<int>(parsed));
    }
    // Customization is additive. Old bodies are accepted with the documented
    // defaults, while a present value must be well typed.
    std::optional<std::string> description;
    if (value.isMember("description") && !value["description"].isNull()) {
        if (!value["description"].isString()) return std::nullopt;
        auto text = value["description"].asString();
        if (text.find('\0') != std::string::npos || text.size() > 500)
            return std::nullopt;
        description = text;
    }
    std::string category_name;
    if (value.isMember("categoryName")) {
        if (!value["categoryName"].isString()) return std::nullopt;
        category_name = value["categoryName"].asString();
        if (category_name.empty() || category_name.find('\0') != std::string::npos)
            return std::nullopt;
    }
    bool category_special = false;
    if (value.isMember("categorySpecial")) {
        if (!value["categorySpecial"].isBool()) return std::nullopt;
        category_special = value["categorySpecial"].asBool();
    }
    std::vector<CatalogIngredient> ingredients;
    if (value.isMember("ingredients")) {
        if (!value["ingredients"].isArray()) return std::nullopt;
        std::set<int> ingredient_ids;
        for (const auto& raw : value["ingredients"]) {
            if (!raw.isObject()) return std::nullopt;
            long long ingredient_id = 0;
            if (!positive_integer(raw["id"], ingredient_id) ||
                !ingredient_ids.insert(static_cast<int>(ingredient_id)).second)
                return std::nullopt;
            if (!raw["name"].isString()) return std::nullopt;
            auto name = raw["name"].asString();
            if (name.empty() || name.size() > 80 ||
                name.find('\0') != std::string::npos)
                return std::nullopt;
            ingredients.push_back({static_cast<int>(ingredient_id), name});
        }
        std::sort(ingredients.begin(), ingredients.end(),
            [](const CatalogIngredient& left, const CatalogIngredient& right) {
                return left.id < right.id;
            });
    }
    return CatalogProduct{static_cast<int>(id), value["name"].asString(),
        value["value"].asInt64(), value["active"].asBool(),
        static_cast<int>(menu_id), static_cast<int>(category_id),
        std::move(hall_ids), {}, description, category_name, category_special,
        std::move(ingredients)};
}
}  // namespace
std::optional<CatalogProduct> parse_product_upserted(const std::string& body) {
    try {
        auto json = strict_json(body);
        if (!json.isObject() || !json["kind"].isString() ||
            json["kind"].asString() != "product.upserted")
            return std::nullopt;
        long long product_id = 0;
        if (!positive_integer(json["productId"], product_id)) return std::nullopt;
        if (!json["occurredAt"].isString() || json["occurredAt"].asString().empty())
            return std::nullopt;
        return parse_product(json["product"], static_cast<int>(product_id));
    } catch (const std::exception&) {
        return std::nullopt;
    }
}
}  // namespace operation
