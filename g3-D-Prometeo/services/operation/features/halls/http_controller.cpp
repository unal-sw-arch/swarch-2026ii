#include "http_controller.h"
#include "domain.h"
#include "../auth/crypto.h"
#include "../events/domain.h"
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
    long long permissions_version, const std::string& kind,
    std::optional<int> entity_id, Json::Value fields) {
    try {
        events_.publish(operation_event(hall_id, layout_version, permissions_version,
            kind, entity_id, fields, clock_()));
    } catch (const std::exception&) {
        // Publishing is best effort after COMMIT: log without secrets, keep
        // the committed change and the client response, never retry.
        std::cerr << "Operation event not published; transport unavailable "
                     "(no automatic retry)\n";
    }
}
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
                "hall.created", std::nullopt, fields);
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
                    change->hidden ? "hall.hidden" : "hall.shown", std::nullopt, fields);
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
                    "table.updated", table_id,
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
                    "wall.updated", wall_id,
                    selected_fields(wall_json(update->wall), update->changed));
            return response(200, wall_update_json(update->wall, update->layout_version));
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/employees)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto user_id = parse_assignment_user(json_body(request));
            auto change = repository_.assign_employee(id, user_id);
            if (change.effective)
                publish(id, change.layout_version, change.permissions_version,
                    "employee.assigned", user_id, Json::Value(Json::nullValue));
            return response(204);
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/employees/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int user_id = required_id(match[2].str());
            auto change = repository_.remove_employee(id, user_id);
            if (change.effective)
                publish(id, change.layout_version, change.permissions_version,
                    "employee.removed", user_id, Json::Value(Json::nullValue));
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/tables)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto change = repository_.create_table(id, parse_create_table(json_body(request)));
            publish(id, change.layout_version, change.permissions_version,
                "table.created", change.id, without_id(table_json(change)));
            return response(201, table_json(change));
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/tables/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int table_id = required_id(match[2].str(), "TABLE_NOT_FOUND");
            auto change = repository_.delete_table(id, table_id);
            publish(id, change.layout_version, change.permissions_version,
                "table.deleted", change.entity_id, Json::Value(Json::nullValue));
            return response(204);
        }
        if (verb == "POST" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/walls)"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            auto change = repository_.create_wall(id, parse_create_wall(json_body(request)));
            publish(id, change.layout_version, change.permissions_version,
                "wall.created", change.id, without_id(wall_json(change)));
            return response(201, wall_json(change));
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/walls/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int wall_id = required_id(match[2].str(), "WALL_NOT_FOUND");
            auto change = repository_.delete_wall(id, wall_id);
            publish(id, change.layout_version, change.permissions_version,
                "wall.deleted", change.entity_id, Json::Value(Json::nullValue));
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
                "group.created", change.id, fields);
            return response(201, group_json(change));
        }
        if (verb == "DELETE" &&
            std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/groups/([^/]+))"))) {
            require_admin(proof);
            int id = required_id(match[1].str());
            int group_id = required_id(match[2].str(), "GROUP_NOT_FOUND");
            auto change = repository_.delete_group(id, group_id);
            publish(id, change.layout_version, change.permissions_version,
                "group.deleted", change.entity_id, Json::Value(Json::nullValue));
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
                    "group.member_added", change.entity_id, fields);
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
                    "group.member_removed", change.entity_id, fields);
            }
            return response(204);
        }
        return error_response(404, "NOT_FOUND");
    } catch (const AuthError& e) { return error_response(e.status, e.what()); }
    catch (const std::exception&) { return error_response(500, "INTERNAL_ERROR"); }
}
}  // namespace operation
