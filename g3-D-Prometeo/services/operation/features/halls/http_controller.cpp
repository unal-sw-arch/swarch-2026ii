#include "http_controller.h"
#include "domain.h"
#include <algorithm>
#include <charconv>
#include <regex>
namespace operation {
namespace {
drogon::HttpResponsePtr response(int status, const Json::Value& body) {
    auto result = drogon::HttpResponse::newHttpJsonResponse(body);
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
bool hall_id(const std::string& raw, int& id) {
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
}  // namespace
void HttpController::register_routes() {
    drogon::app().registerHandlerViaRegex("/api/v1/operation.*",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) { dispatch(request, std::move(callback)); },
        {drogon::Get});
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
        if (verb != "GET") throw AuthError(404, "NOT_FOUND");
        if (path == "/api/v1/operation/halls")
            return response(200, listed_halls(repository_.halls(proof.user_id), proof));
        std::smatch match;
        if (std::regex_match(path, match, std::regex(R"(/api/v1/operation/halls/([^/]+)/layout)"))) {
            int id = 0;
            if (!hall_id(match[1].str(), id)) throw AuthError(404, "HALL_NOT_FOUND");
            auto layout = repository_.layout(proof.user_id, id);
            if (!layout) throw AuthError(404, "HALL_NOT_FOUND");
            if (!can_view_layout(proof, layout->hall)) throw AuthError(403, "HALL_FORBIDDEN");
            return response(200, layout_json(*layout));
        }
        return error_response(404, "NOT_FOUND");
    } catch (const AuthError& e) { return error_response(e.status, e.what()); }
    catch (const std::exception&) { return error_response(500, "INTERNAL_ERROR"); }
}
}  // namespace operation
