#include "http_controller.h"
#include "domain.h"
#include "../auth/crypto.h"
#include "../activities/domain.h"
#include "../events/domain.h"
#include "../orders/domain.h"
#include <algorithm>
#include <cctype>
#include <charconv>
#include <iostream>
#include <regex>
namespace operation {
namespace {
drogon::HttpResponsePtr response(int status, const Json::Value& body = Json::nullValue) {
    auto result = status == 204 ? drogon::HttpResponse::newHttpResponse() :
        drogon::HttpResponse::newHttpJsonResponse(body);
    result->setStatusCode(static_cast<drogon::HttpStatusCode>(status));
    result->addHeader("Cache-Control", "no-store");
    return result;
}
drogon::HttpResponsePtr error_response(int status, const std::string& code) {
    Json::Value body;
    body["error"] = code;
    auto result = response(status, body);
    if (status == 401) result->addHeader("WWW-Authenticate", "DPoP");
    return result;
}
std::string method(const drogon::HttpRequestPtr& request) {
    return request->isHead() ? "HEAD" : request->methodString();
}
bool json_type(std::string value) {
    value = value.substr(0, value.find(';'));
    auto first = value.find_first_not_of(" \t"), last = value.find_last_not_of(" \t");
    if (first == std::string::npos) return false;
    value = value.substr(first, last - first + 1);
    std::transform(value.begin(), value.end(), value.begin(),
        [](unsigned char c) { return std::tolower(c); });
    return value == "application/json";
}
Json::Value json_body(const drogon::HttpRequestPtr& request) {
    if (!json_type(request->getHeader("content-type"))) throw AuthError(400, "INVALID_JSON");
    Json::Value body;
    try { body = strict_json(std::string(request->body())); }
    catch (const std::exception&) { throw AuthError(400, "INVALID_JSON"); }
    if (!body.isObject()) throw AuthError(400, "INVALID_JSON");
    return body;
}
void require_admin(const ValidatedProof& principal) {
    if (principal.role != Role::Admin) throw AuthError(403, "ADMIN_REQUIRED");
}
bool positive_id(const std::string& raw, int& id) {
    if (raw.empty() || raw.size() > 10 || raw.find_first_not_of("0123456789") != std::string::npos)
        return false;
    auto [end, error] = std::from_chars(raw.data(), raw.data() + raw.size(), id);
    return error == std::errc{} && end == raw.data() + raw.size() && id > 0;
}
Json::Value listed_halls(const std::vector<Hall>& halls, const ValidatedProof& principal) {
    std::vector<const Hall*> visible;
    for (const auto& hall : halls)
        if (can_list_hall(principal, hall)) visible.push_back(&hall);
    std::sort(visible.begin(), visible.end(), [](const Hall* left, const Hall* right) {
        return left->id < right->id;
    });
    Json::Value body;
    body["halls"] = Json::Value(Json::arrayValue);
    for (const auto* hall : visible) body["halls"].append(hall_json(*hall));
    return body;
}
int required_id(const std::string& raw, const char* missing = "HALL_NOT_FOUND") {
    int id = 0;
    if (!positive_id(raw, id)) throw AuthError(404, missing);
    return id;
}
Json::Value without_id(Json::Value entity) {
    entity.removeMember("id");
    return entity;
}
Json::Value selected_fields(const Json::Value& entity,
    const std::vector<std::string>& names) {
    Json::Value fields(Json::objectValue);
    for (const auto& name : names) fields[name] = entity[name];
    return fields;
}
}  // namespace
void HttpController::register_routes() {
    drogon::app().registerHandlerViaRegex("/api/v1/operation.*",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) { dispatch(request, std::move(callback)); },
        {drogon::Get, drogon::Post, drogon::Patch, drogon::Delete});
    drogon::app().registerHandler("/health",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) { dispatch(request, std::move(callback)); },
        {drogon::Get});
    drogon::app().setDefaultHandler([](const drogon::HttpRequestPtr&, Callback&& callback) {
        callback(error_response(404, "NOT_FOUND"));
    });
}
void HttpController::dispatch(const drogon::HttpRequestPtr& request, Callback callback) {
    if (!pool_.submit([this, request, callback] { callback(handle(request)); }))
        callback(error_response(503, "DATABASE_UNAVAILABLE"));
}
void HttpController::authorize_layout_edit(const ValidatedProof& principal, int hall_id) {
    if (principal.role == Role::Admin) return;
    auto hall = repository_.hall_for_user(principal.user_id, hall_id);
    if (!hall) throw AuthError(404, "HALL_NOT_FOUND");
    if (!can_edit_layout(principal, *hall)) throw AuthError(403, "HALL_FORBIDDEN");
}
void HttpController::publish(int hall_id, long long layout_version,
    long long permissions_version, long long orders_version,
    const std::string& kind, std::optional<int> entity_id, Json::Value fields) {
    try {
        events_.publish(operation_event(hall_id, layout_version, permissions_version,
            orders_version, kind, entity_id, fields, clock_()));
    } catch (const std::exception&) {
        // Publishing is best effort after COMMIT: log without secrets, keep
        // the committed change and the client response, never retry.
        std::cerr << "Operation event not published; transport unavailable "
                     "(no automatic retry)\n";
    }
}
void HttpController::authorize_hall_view(const ValidatedProof& principal, int hall_id) {
    if (principal.role == Role::Admin) return;
    auto hall = repository_.hall_for_user(principal.user_id, hall_id);
    if (!hall) throw AuthError(404, "HALL_NOT_FOUND");
    if (!can_view_layout(principal, *hall)) throw AuthError(403, "HALL_FORBIDDEN");
}
void HttpController::authorize_order(const ValidatedProof& principal, int order_id) {
    if (principal.role == Role::Admin) return;
    auto found = orders_.order_with_hall(principal.user_id, order_id);
    if (!found) throw AuthError(404, "ORDER_NOT_FOUND");
    if (!can_view_layout(principal, found->hall)) throw AuthError(403, "HALL_FORBIDDEN");
}
void HttpController::publish_order(const OrderChange& change, const std::string& kind) {
    Json::Value fields;
    fields["order"] = order_json(change.order);
    publish(change.order.hall_id, change.layout_version, change.permissions_version,
        change.orders_version, kind, change.order.id, fields);
}
void HttpController::record_activity(const ValidatedProof& principal,
    const std::string& type, const std::string& modification,
    std::optional<int> hall_id) {
    try {
        repository_.record_activity(Activity{0, principal.user_id, principal.author_name,
            hall_id, type, modification, {}});
    } catch (const std::exception&) {
        // The mutation is already committed. Keep its response and log without
        // secrets; the activity is best effort, with no retry.
        std::cerr << "Operation activity not recorded; database unavailable "
                     "(no automatic retry)\n";
    }
}
namespace {
Json::Value optional_json_body(const drogon::HttpRequestPtr& request) {
    if (request->body().empty()) return Json::Value(Json::nullValue);
    return json_body(request);
}
}  // namespace
drogon::HttpResponsePtr HttpController::handle(const drogon::HttpRequestPtr& request) {
    try {
        auto path = request->path(), verb = method(request);
        if (path == "/health" && verb == "GET") {
            if (!repository_.healthy()) throw AuthError(503, "DATABASE_UNAVAILABLE");
            Json::Value body;
            body["status"] = "ok";
            body["database"] = "ok";
            return response(200, body);
        }
        if (!path.starts_with("/api/v1/operation")) throw AuthError(404, "NOT_FOUND");
        auto original = request->getOriginalPath();
        if (original.empty()) original = path;  // Constructed test requests.
        auto proof = security_.validate(request->getHeader("authorization"), request->getHeader("dpop"), verb, original);
        if (!repository_.consume(proof, clock_())) throw AuthError(401, "INVALID_DPOP_PROOF");
        if (verb == "GET") {
            if (path == "/api/v1/operation/halls")
                return response(200, listed_halls(repository_.halls(proof.user_id), proof));
            if (path == "/api/v1/operation/employees") {
                require_admin(proof);
                return response(200,
                    employee_assignments_json(repository_.employee_assignments()));
            }
            if (path == "/api/v1/operation/activities") {
                require_admin(proof);
                auto raw_limit = request->getParameter("limit");
                auto limit = raw_limit.empty() ? 100 : parse_activity_limit(raw_limit);
                return response(200, activities_json(repository_.activities(limit)));
            }
            std::smatch match;
            if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/versions)"))) {
                int id = required_id(match[1].str());
                auto versions = repository_.versions(proof.user_id, id);
                if (!versions) throw AuthError(404, "HALL_NOT_FOUND");
                if (!can_view_layout(proof, versions->hall)) throw AuthError(403, "HALL_FORBIDDEN");
                return response(200, versions_json(*versions));
            }
            if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/employees)"))) {
                require_admin(proof);
                int id = required_id(match[1].str());
                auto user_ids = repository_.employee_ids(id);
                if (!user_ids) throw AuthError(404, "HALL_NOT_FOUND");
                return response(200, employee_ids_json(*user_ids));
            }
            if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/layout)"))) {
                int id = required_id(match[1].str());
                auto layout = repository_.layout(proof.user_id, id);
                if (!layout) throw AuthError(404, "HALL_NOT_FOUND");
                if (!can_view_layout(proof, layout->hall)) throw AuthError(403, "HALL_FORBIDDEN");
                return response(200, layout_json(*layout));
            }
            if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/products)"))) {
                int id = required_id(match[1].str());
                auto products = orders_.products_for_hall(proof.user_id, id);
                if (!products) throw AuthError(404, "HALL_NOT_FOUND");
                if (!can_view_layout(proof, products->hall)) throw AuthError(403, "HALL_FORBIDDEN");
                return response(200, products_json(*products));
            }
            if (std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/orders/history/summary)"))) {
                require_admin(proof);
                int id = required_id(match[1].str());
                auto summary = orders_.order_history_summary(id);
                if (!summary) throw AuthError(404, "HALL_NOT_FOUND");
                return response(200, order_history_summary_json(*summary));
            }
            if (std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/orders/history)"))) {
                int id = required_id(match[1].str());
                auto raw_limit = request->getParameter("limit");
                auto limit = raw_limit.empty() ? 50 : parse_history_limit(raw_limit);
                auto status = parse_history_status(request->getParameter("status"));
                auto from = parse_history_time(request->getParameter("from"));
                auto to = parse_history_time(request->getParameter("to"));
                auto payment_method = parse_history_payment_method(
                    request->getParameter("paymentMethod"));
                auto history = orders_.order_history(proof.user_id, id, status, limit,
                    from, to, payment_method);
                if (!history) throw AuthError(404, "HALL_NOT_FOUND");
                if (!can_view_layout(proof, history->hall)) throw AuthError(403, "HALL_FORBIDDEN");
                return response(200, order_history_json(*history));
            }
            if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/orders)"))) {
                int id = required_id(match[1].str());
                auto snapshot = orders_.orders_snapshot(proof.user_id, id);
                if (!snapshot) throw AuthError(404, "HALL_NOT_FOUND");
                if (!can_view_layout(proof, snapshot->hall)) throw AuthError(403, "HALL_FORBIDDEN");
                return response(200, orders_snapshot_json(*snapshot));
            }
            if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+))"))) {
                int id = required_id(match[1].str(), "ORDER_NOT_FOUND");
                auto found = orders_.order_with_hall(proof.user_id, id);
                if (!found) throw AuthError(404, "ORDER_NOT_FOUND");
                if (!can_view_layout(proof, found->hall)) throw AuthError(403, "HALL_FORBIDDEN");
                Json::Value body;
                body["order"] = order_json(found->order);
                return response(200, body);
            }
        }
        // Writes are checked after the replay was consumed, so a rejected
        // request still spends its jti, exactly like catalog mutations.
        std::smatch match;
        if (verb == "POST" && path == "/api/v1/operation/halls") {
            require_admin(proof);
            auto change = repository_.create_hall(parse_create_hall(json_body(request)));
            Json::Value fields;
            fields["name"] = change.name;
            publish(change.id, change.layout_version, change.permissions_version,
                change.orders_version, "hall.created", std::nullopt, fields);
            record_activity(proof, "Salones", "Salón \"" + change.name + "\" creado",
                change.id);
            return response(201, hall_json(change));
        }
        if (verb == "PATCH" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto hidden = parse_update_hall(json_body(request));
            auto change = repository_.update_hall_hidden(id, hidden);
            if (!change) throw AuthError(404, "HALL_NOT_FOUND");
            if (change->effective) {
                Json::Value fields;
                fields["hidden"] = change->hidden;
                publish(id, change->layout_version, change->permissions_version,
                    change->orders_version,
                    change->hidden ? "hall.hidden" : "hall.shown", std::nullopt, fields);
                record_activity(proof, "Salones", "Salón \"" + change->name + "\" " +
                    (change->hidden ? "ocultado" : "mostrado"), id);
            }
            return response(200, hall_json(*change));
        }
        if (verb == "PATCH" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/tables/([^/]+))"))) {
            int id = required_id(match[1].str());
            authorize_layout_edit(proof, id);
            int table_id = required_id(match[2].str(), "TABLE_NOT_FOUND");
            auto update = repository_.update_table_geometry(id, table_id,
                parse_geometry_patch(json_body(request)));
            if (!update) throw AuthError(404, "TABLE_NOT_FOUND");
            if (update->effective)
                publish(id, update->layout_version, update->permissions_version,
                    update->orders_version, "table.updated", table_id,
                    selected_fields(table_json(update->table), update->changed));
            return response(200, table_update_json(update->table, update->layout_version));
        }
        if (verb == "PATCH" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/walls/([^/]+))"))) {
            int id = required_id(match[1].str());
            authorize_layout_edit(proof, id);
            int wall_id = required_id(match[2].str(), "WALL_NOT_FOUND");
            auto update = repository_.update_wall_geometry(id, wall_id,
                parse_geometry_patch(json_body(request)));
            if (!update) throw AuthError(404, "WALL_NOT_FOUND");
            if (update->effective)
                publish(id, update->layout_version, update->permissions_version,
                    update->orders_version, "wall.updated", wall_id,
                    selected_fields(wall_json(update->wall), update->changed));
            return response(200, wall_update_json(update->wall, update->layout_version));
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/employees)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto user_id = parse_assignment_user(json_body(request));
            auto change = repository_.assign_employee(id, user_id);
            if (change.effective) {
                publish(id, change.layout_version, change.permissions_version,
                    change.orders_version, "employee.assigned", user_id,
                    Json::Value(Json::nullValue));
                record_activity(proof, "Empleados", "Empleado " + std::to_string(user_id) +
                    " asignado al salón " + std::to_string(id), id);
            }
            return response(204);
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/employees/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int user_id = required_id(match[2].str());
            auto change = repository_.remove_employee(id, user_id);
            if (change.effective) {
                publish(id, change.layout_version, change.permissions_version,
                    change.orders_version, "employee.removed", user_id,
                    Json::Value(Json::nullValue));
                record_activity(proof, "Empleados", "Empleado " + std::to_string(user_id) +
                    " desasignado del salón " + std::to_string(id), id);
            }
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/tables)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto change = repository_.create_table(id, parse_create_table(json_body(request)));
            publish(id, change.layout_version, change.permissions_version,
                change.orders_version, "table.created", change.id,
                without_id(table_json(change)));
            record_activity(proof, "Layout", "Mesa \"" + change.identifier +
                "\" creada en el salón " + std::to_string(id), id);
            return response(201, table_json(change));
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/tables/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int table_id = required_id(match[2].str(), "TABLE_NOT_FOUND");
            auto change = repository_.delete_table(id, table_id);
            publish(id, change.layout_version, change.permissions_version,
                change.orders_version, "table.deleted", change.entity_id,
                Json::Value(Json::nullValue));
            record_activity(proof, "Layout", "Mesa " + std::to_string(table_id) +
                " eliminada del salón " + std::to_string(id), id);
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/walls)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto change = repository_.create_wall(id, parse_create_wall(json_body(request)));
            publish(id, change.layout_version, change.permissions_version,
                change.orders_version, "wall.created", change.id,
                without_id(wall_json(change)));
            record_activity(proof, "Layout", "Pared " + std::to_string(change.id) +
                " creada en el salón " + std::to_string(id), id);
            return response(201, wall_json(change));
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/walls/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int wall_id = required_id(match[2].str(), "WALL_NOT_FOUND");
            auto change = repository_.delete_wall(id, wall_id);
            publish(id, change.layout_version, change.permissions_version,
                change.orders_version, "wall.deleted", change.entity_id,
                Json::Value(Json::nullValue));
            record_activity(proof, "Layout", "Pared " + std::to_string(wall_id) +
                " eliminada del salón " + std::to_string(id), id);
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/groups)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto change = repository_.create_group(id, parse_create_group(json_body(request)));
            Json::Value fields;
            fields["visibleIdentifier"] = change.visible_identifier;
            publish(id, change.layout_version, change.permissions_version,
                change.orders_version, "group.created", change.id, fields);
            record_activity(proof, "Layout", "Grupo \"" + change.visible_identifier +
                "\" creado en el salón " + std::to_string(id), id);
            return response(201, group_json(change));
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/groups/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int group_id = required_id(match[2].str(), "GROUP_NOT_FOUND");
            auto change = repository_.delete_group(id, group_id);
            publish(id, change.layout_version, change.permissions_version,
                change.orders_version, "group.deleted", change.entity_id,
                Json::Value(Json::nullValue));
            record_activity(proof, "Layout", "Grupo " + std::to_string(group_id) +
                " eliminado del salón " + std::to_string(id), id);
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/groups/([^/]+)/tables)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int group_id = required_id(match[2].str(), "GROUP_NOT_FOUND");
            auto table_id = parse_group_table(json_body(request));
            auto change = repository_.add_table_to_group(id, group_id, table_id);
            if (change.effective) {
                Json::Value fields;
                fields["tableId"] = table_id;
                publish(id, change.layout_version, change.permissions_version,
                    change.orders_version, "group.member_added", change.entity_id,
                    fields);
                record_activity(proof, "Layout", "Mesa " + std::to_string(table_id) +
                    " enlazada al grupo " + std::to_string(group_id), id);
            }
            return response(204);
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/groups/([^/]+)/tables/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int group_id = required_id(match[2].str(), "GROUP_NOT_FOUND");
            int table_id = 0;
            positive_id(match[3].str(), table_id);  // A malformed id is simply absent.
            auto change = repository_.remove_table_from_group(id, group_id, table_id);
            if (change.effective) {
                Json::Value fields;
                fields["tableId"] = table_id;
                publish(id, change.layout_version, change.permissions_version,
                    change.orders_version, "group.member_removed", change.entity_id,
                    fields);
                record_activity(proof, "Layout", "Mesa " + std::to_string(table_id) +
                    " desenlazada del grupo " + std::to_string(group_id), id);
            }
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/halls/([^/]+)/tables/([^/]+)/orders)"))) {
            int hall_id = required_id(match[1].str());
            int table_id = required_id(match[2].str(), "TABLE_NOT_FOUND");
            authorize_hall_view(proof, hall_id);
            if (!request->body().empty())
                if (!json_body(request).empty()) throw AuthError(400, "INVALID_JSON");
            auto change = orders_.create_table_order(hall_id, table_id, proof.user_id);
            if (change.effective) {
                publish_order(change, "order.created");
                record_activity(proof, "Pedidos", "Pedido " +
                    std::to_string(change.order.id) + " creado en la mesa " +
                    std::to_string(table_id), hall_id);
            }
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(change.created ? 201 : 200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/orders)"))) {
            int hall_id = required_id(match[1].str());
            authorize_hall_view(proof, hall_id);
            auto customer = parse_create_external(json_body(request));
            auto change = orders_.create_external_order(hall_id, customer, proof.user_id);
            publish_order(change, "order.created");
            record_activity(proof, "Pedidos", "Pedido " + std::to_string(change.order.id) +
                " externo creado", hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(201, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/items/batch)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_add_items_batch(json_body(request));
            auto change = orders_.add_items_batch(order_id, command);
            publish_order(change, "order.item_added");
            record_activity(proof, "Pedidos", std::to_string(command.items.size()) +
                " líneas añadidas al pedido " + std::to_string(order_id),
                change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+)/items)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_add_item(json_body(request));
            auto change = orders_.add_item(order_id, command);
            publish_order(change, "order.item_added");
            record_activity(proof, "Pedidos", "Línea añadida al pedido " +
                std::to_string(order_id), change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "PATCH" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+))"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_update_order(json_body(request));
            auto change = orders_.update_order(order_id, command);
            if (change.effective) {
                publish_order(change, "order.updated");
                record_activity(proof, "Pedidos", "Nota del pedido " +
                    std::to_string(order_id) + " actualizada",
                    change.order.hall_id);
            }
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "PATCH" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/items/([^/]+))"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            int item_id = required_id(match[2].str(), "ITEM_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_update_item(json_body(request));
            auto change = orders_.update_item(order_id, item_id, command);
            if (change.effective) {
                publish_order(change, "order.item_updated");
                record_activity(proof, "Pedidos", "Línea " + std::to_string(item_id) +
                    " del pedido " + std::to_string(order_id) + " actualizada",
                    change.order.hall_id);
            }
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/items/([^/]+))"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            int item_id = required_id(match[2].str(), "ITEM_NOT_FOUND");
            authorize_order(proof, order_id);
            auto change = orders_.remove_item(order_id, item_id);
            publish_order(change, "order.item_removed");
            record_activity(proof, "Pedidos", "Línea " + std::to_string(item_id) +
                " eliminada del pedido " + std::to_string(order_id),
                change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/items/([^/]+)/deliver)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            int item_id = required_id(match[2].str(), "ITEM_NOT_FOUND");
            authorize_order(proof, order_id);
            auto quantity = parse_delivery_quantity(json_body(request));
            auto change = orders_.deliver(order_id, item_id, quantity);
            publish_order(change, "order.delivered");
            record_activity(proof, "Pedidos", "Entrega registrada en el pedido " +
                std::to_string(order_id), change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/items/([^/]+)/undo-delivery)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            int item_id = required_id(match[2].str(), "ITEM_NOT_FOUND");
            authorize_order(proof, order_id);
            auto change = orders_.undo_delivery(order_id, item_id);
            publish_order(change, "order.delivery_undone");
            record_activity(proof, "Pedidos", "Entrega deshecha en el pedido " +
                std::to_string(order_id), change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+)/deliver-all)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto change = orders_.deliver_all(order_id);
            if (change.effective) {
                publish_order(change, "order.delivered");
                record_activity(proof, "Pedidos", "Pedido " +
                    std::to_string(order_id) + " entregado por completo",
                    change.order.hall_id);
            }
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+)/transfer)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto table_id = parse_transfer_table(json_body(request));
            auto change = orders_.transfer(order_id, table_id);
            if (change.effective) {
                publish_order(change, "order.transferred");
                record_activity(proof, "Pedidos", "Pedido " +
                    std::to_string(order_id) + " trasladado a la mesa " +
                    std::to_string(table_id), change.order.hall_id);
            }
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+)/payments)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_payment(json_body(request));
            auto change = orders_.pay(order_id, command, proof.user_id);
            publish_order(change, change.order.status == OrderStatus::Closed
                ? "order.closed" : "order.payment_added");
            record_activity(proof, "Pedidos", change.order.status == OrderStatus::Closed
                ? "Pedido " + std::to_string(order_id) + " cobrado y cerrado con pago de " +
                    std::to_string(command.amount)
                : "Pago de " + std::to_string(command.amount) +
                    " registrado en el pedido " + std::to_string(order_id),
                change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/orders/([^/]+)/close)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_close(optional_json_body(request),
                !request->body().empty());
            auto change = orders_.close(order_id, proof.user_id, command);
            if (change.effective) {
                publish_order(change, "order.closed");
                record_activity(proof, "Pedidos", "Pedido " +
                    std::to_string(order_id) + " cerrado", change.order.hall_id);
            }
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/accounts)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_create_account(json_body(request));
            auto change = orders_.create_account(order_id, command, proof.user_id);
            publish_order(change, "order.accounts_changed");
            record_activity(proof, "Pedidos", "Cuenta " +
                account_kind_text(command.kind) + " creada en el pedido " +
                std::to_string(order_id), change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/accounts/([^/]+))"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            int account_id = required_id(match[2].str(), "ACCOUNT_NOT_FOUND");
            authorize_order(proof, order_id);
            auto change = orders_.delete_account(order_id, account_id, proof.user_id);
            publish_order(change, "order.accounts_changed");
            record_activity(proof, "Pedidos", "Cuenta " + std::to_string(account_id) +
                " eliminada del pedido " + std::to_string(order_id),
                change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        if (verb == "POST" &&
            std::regex_match(path, match,
                std::regex(R"(/api/v1/operation/orders/([^/]+)/accounts/([^/]+)/pay)"))) {
            int order_id = required_id(match[1].str(), "ORDER_NOT_FOUND");
            int account_id = required_id(match[2].str(), "ACCOUNT_NOT_FOUND");
            authorize_order(proof, order_id);
            auto command = parse_account_payment(json_body(request));
            auto change = orders_.pay_account(order_id, account_id, command,
                proof.user_id);
            publish_order(change, change.order.status == OrderStatus::Closed
                ? "order.closed" : "order.account_paid");
            record_activity(proof, "Pedidos", "Cuenta " + std::to_string(account_id) +
                " cobrada en el pedido " + std::to_string(order_id),
                change.order.hall_id);
            Json::Value body;
            body["order"] = order_json(change.order);
            return response(200, body);
        }
        return error_response(404, "NOT_FOUND");
    } catch (const AuthError& e) { return error_response(e.status, e.what()); }
    catch (const std::exception&) { return error_response(500, "INTERNAL_ERROR"); }
}
}  // namespace operation
