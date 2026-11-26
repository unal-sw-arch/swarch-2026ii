#include "product_events.h"
#include <algorithm>
#include <cstdio>
#include <ctime>
#include <iostream>
namespace catalog {
namespace {
std::string utc_timestamp(Timestamp value) {
    std::time_t seconds = value;
    std::tm parts{};
    if (!gmtime_r(&seconds, &parts)) throw std::runtime_error("invalid event timestamp");
    char buffer[32];
    if (!std::strftime(buffer, sizeof(buffer), "%Y-%m-%dT%H:%M:%SZ", &parts))
        throw std::runtime_error("invalid event timestamp");
    return buffer;
}
Ids unique_ids(Ids values) {
    std::sort(values.begin(), values.end());
    values.erase(std::unique(values.begin(), values.end()), values.end());
    return values;
}
Json::Value projection(const Json::Value& product) {
    Json::Value value;
    value["id"] = product["id"];
    value["name"] = product["name"];
    value["value"] = Json::Int64(product["value"].asInt64());
    value["active"] = product["active"];
    value["menuId"] = product["menuId"];
    value["categoryId"] = product["categoryId"];
    value["hallIds"] = product["hallIds"];
    // Customization fields are additive. A caller that still builds the old
    // seven-field projection publishes the documented defaults instead of
    // emitting a partial/invalid body.
    value["description"] = product.isMember("description")
        ? product["description"] : Json::Value(Json::nullValue);
    value["categoryName"] = product.isMember("categoryName")
        ? product["categoryName"] : Json::Value("");
    value["categorySpecial"] = product.isMember("categorySpecial")
        ? product["categorySpecial"] : Json::Value(false);
    value["ingredients"] = product.isMember("ingredients") && product["ingredients"].isArray()
        ? product["ingredients"] : Json::Value(Json::arrayValue);
    return value;
}
}
Ids effective_hall_ids(Ids primary_halls, Ids product_halls) {
    primary_halls.insert(primary_halls.end(), product_halls.begin(), product_halls.end());
    return unique_ids(primary_halls);
}
Ids affected_product_ids(Ids previous_primary, Ids previous_assigned,
                         Ids current_primary, Ids current_assigned) {
    for (const auto* values : {&previous_assigned, &current_primary, &current_assigned})
        previous_primary.insert(previous_primary.end(), values->begin(), values->end());
    return unique_ids(previous_primary);
}
std::string product_upserted_event(const Json::Value& product, Timestamp occurred_at) {
    Json::Value event;
    event["kind"] = "product.upserted";
    event["productId"] = product["id"];
    event["product"] = projection(product);
    event["occurredAt"] = utc_timestamp(occurred_at);
    Json::StreamWriterBuilder writer;
    writer["indentation"] = "";
    return Json::writeString(writer, event);
}
void ProductEventPublisher::publish(const Json::Value& product) {
    try {
        transport_.publish(product_upserted_event(product, clock_()));
    } catch (const std::exception&) {
        // Sin outbox ni replay: el siguiente bootstrap o evento reconstruye la
        // proyección. Nunca se exponen cuerpos, credenciales ni detalles.
        std::cerr << "Catalog product event not published; transport unavailable "
                     "(no automatic retry)\n";
    }
}
void ProductEventPublisher::bootstrap(const std::vector<Json::Value>& products) {
    for (const auto& product : products) publish(product);
}
}
