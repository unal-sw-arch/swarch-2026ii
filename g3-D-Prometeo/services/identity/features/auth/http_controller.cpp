#include "http_controller.h"
#include "crypto.h"
#include <algorithm>
#include <cctype>
namespace identity {
namespace {
drogon::HttpResponsePtr json_response(int status, const Json::Value& json) {
    auto response = drogon::HttpResponse::newHttpJsonResponse(json);
    response->setStatusCode(static_cast<drogon::HttpStatusCode>(status));
    response->addHeader("Cache-Control", "no-store");
    return response;
}
drogon::HttpResponsePtr error_response(int status, const std::string& code) {
    Json::Value json;
    json["error"] = code;
    auto response = json_response(status, json);
    response->addHeader("WWW-Authenticate", "DPoP");
    return response;
}
Json::Value session_json(const Session& session) {
    Json::Value json;
    json["expiresAt"] = iso8601(session.expires_at);
    auto& user = json["user"];
    user["id"] = session.user.id;
    user["fullName"] = session.user.full_name;
    user["username"] = session.user.username;
    user["role"] = text(session.user.role);
    return json;
}
std::string method(const drogon::HttpRequestPtr& request) {
    // Drogon routes HEAD through GET internally; never validate its proof as GET.
    return request->isHead() ? "HEAD" : request->methodString();
}
bool json_content_type(const std::string& header) {
    auto mime = header.substr(0, header.find(';'));
    auto first = mime.find_first_not_of(" \t"), last = mime.find_last_not_of(" \t");
    if (first == std::string::npos) return false;
    mime = mime.substr(first, last - first + 1);
    std::transform(mime.begin(), mime.end(), mime.begin(),
        [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return mime == "application/json";
}
}
void HttpController::register_routes() {
    auto register_route = [this](const std::string& path, drogon::HttpMethod verb) {
        // Pass an owning temporary. Drogon's forwarding template otherwise stores
        // an lvalue lambda by reference after this registration function returns.
        drogon::app().registerHandler(path,
            [this](const drogon::HttpRequestPtr& request, Callback&& callback) {
                dispatch(request, std::move(callback));
            }, {verb});
    };
    register_route("/api/v1/auth/login", drogon::Post);
    register_route("/api/v1/auth/session", drogon::Get);
    register_route("/api/v1/auth/logout", drogon::Post);
    register_route("/health", drogon::Get);
    register_route("/.well-known/jwks.json", drogon::Get);
    drogon::app().setDefaultHandler([](const drogon::HttpRequestPtr&, Callback&& callback) {
        callback(error_response(404, "NOT_FOUND"));
    });
    drogon::app().registerPreSendingAdvice([](const drogon::HttpRequestPtr& request,
        const drogon::HttpResponsePtr& response) {
        if (request->path().starts_with("/api/v1/auth/")) response->addHeader("Cache-Control", "no-store");
    });
}
void HttpController::dispatch(const drogon::HttpRequestPtr& request, Callback callback) {
    if (!pool_.submit([this, request, callback] { callback(handle(request)); }))
        callback(error_response(503, "DATABASE_UNAVAILABLE"));
}
drogon::HttpResponsePtr HttpController::handle(const drogon::HttpRequestPtr& request) {
    try {
        const auto& path = request->path();
        if (path == "/health") {
            if (!health_()) throw AuthError(503, "DATABASE_UNAVAILABLE");
            Json::Value json;
            json["status"] = "ok";
            json["database"] = "ok";
            return json_response(200, json);
        }
        if (path == "/.well-known/jwks.json") return json_response(200, tokens_.jwks());
        if (path == "/api/v1/auth/login") return login(request);
        if (path == "/api/v1/auth/session" || path == "/api/v1/auth/logout")
            return authenticated(request);
        return error_response(404, "NOT_FOUND");
    } catch (const AuthError& error) { return error_response(error.status, error.what()); }
    catch (const std::exception&) {
        // No exception text: third-party exceptions may contain sensitive input.
        return error_response(500, "INTERNAL_ERROR");
    }
}
drogon::HttpResponsePtr HttpController::login(const drogon::HttpRequestPtr& request) {
    if (method(request) != "POST") throw AuthError(401, "INVALID_DPOP_PROOF");
    if (!json_content_type(request->getHeader("content-type")))
        throw AuthError(400, "INVALID_JSON");
    Json::Value body;
    try { body = strict_json(std::string(request->body())); }
    catch (const std::exception&) { throw AuthError(400, "INVALID_JSON"); }
    if (!body.isObject() || !body["username"].isString() || !body["password"].isString() ||
        !body["client"].isString()) throw AuthError(422, "VALIDATION_ERROR");
    auto username = body["username"].asString(), password = body["password"].asString();
    if (username.size() > 256 || normalize_username(username).empty() ||
        password.empty() || password.size() > 4096 ||
        username.find('\0') != std::string::npos || password.find('\0') != std::string::npos)
        throw AuthError(422, "VALIDATION_ERROR");
    auto result = service_.login(username, password, parse_client(body["client"].asString(), true),
        request->getHeader("dpop"), request->getOriginalPath());
    auto json = session_json(result.session);
    json["token"] = result.token;
    json["token_type"] = "DPoP";
    return json_response(200, json);
}
drogon::HttpResponsePtr HttpController::authenticated(const drogon::HttpRequestPtr& request) {
    auto path = request->getOriginalPath();
    if (path.empty()) path = request->path(); // Locally constructed test requests.
    auto is_logout = request->path() == "/api/v1/auth/logout";
    auto session = is_logout
        ? service_.logout(request->getHeader("authorization"), request->getHeader("dpop"),
            request->getHeader("x-prometeo-client"), method(request), path)
        : service_.authenticate(request->getHeader("authorization"), request->getHeader("dpop"),
            request->getHeader("x-prometeo-client"), method(request), path);
    if (!is_logout) return json_response(200, session_json(session));
    auto response = drogon::HttpResponse::newHttpResponse();
    response->setStatusCode(drogon::k204NoContent);
    response->addHeader("Cache-Control", "no-store");
    return response;
}
}
