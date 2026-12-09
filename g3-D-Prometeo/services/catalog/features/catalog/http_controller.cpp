#include "http_controller.h"
#include "../auth/crypto.h"
#include "domain.h"
#include <algorithm>
#include <cctype>
#include <regex>
namespace catalog {
namespace {
drogon::HttpResponsePtr response(int status, const Json::Value& body) {
    auto result = status == 204 ? drogon::HttpResponse::newHttpResponse() :
        drogon::HttpResponse::newHttpJsonResponse(body);
    result->setStatusCode(static_cast<drogon::HttpStatusCode>(status));
    result->addHeader("Cache-Control","no-store");
    return result;
}
drogon::HttpResponsePtr error_response(int status, const std::string& code) {
    Json::Value body; body["error"] = code;
    auto result = response(status,body);
    if (status == 401) result->addHeader("WWW-Authenticate","DPoP");
    return result;
}
std::string method(const drogon::HttpRequestPtr& request) {
    return request->isHead() ? "HEAD" : request->methodString();
}
bool json_type(std::string value) {
    value = value.substr(0,value.find(';'));
    auto first = value.find_first_not_of(" \t"), last = value.find_last_not_of(" \t");
    if (first == std::string::npos) return false;
    value = value.substr(first,last-first+1);
    std::transform(value.begin(),value.end(),value.begin(),[](unsigned char c) { return std::tolower(c); });
    return value == "application/json";
}
Json::Value json_body(const drogon::HttpRequestPtr& request) {
    if (!json_type(request->getHeader("content-type"))) throw AuthError(400,"INVALID_JSON");
    Json::Value body;
    try { body = strict_json(std::string(request->body())); }
    catch (const std::exception&) { throw AuthError(400,"INVALID_JSON"); }
    if (!body.isObject()) throw AuthError(400,"INVALID_JSON");
    return body;
}
}
void HttpController::register_routes() {
    drogon::app().registerHandlerViaRegex("/api/v1/catalog.*",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) { dispatch(request,std::move(callback)); },
        {drogon::Get,drogon::Post,drogon::Put,drogon::Patch,drogon::Delete});
    drogon::app().registerHandler("/health",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) { dispatch(request,std::move(callback)); },
        {drogon::Get});
    drogon::app().setDefaultHandler([](const drogon::HttpRequestPtr&, Callback&& callback) {
        callback(error_response(404,"NOT_FOUND"));
    });
}
void HttpController::dispatch(const drogon::HttpRequestPtr& request, Callback callback) {
    if (!pool_.submit([this,request,callback] { callback(handle(request)); }))
        callback(error_response(503,"DATABASE_UNAVAILABLE"));
}
drogon::HttpResponsePtr HttpController::handle(const drogon::HttpRequestPtr& request) {
    try {
        auto path = request->path(), verb = method(request);
        if (path == "/health" && verb == "GET") {
            if (!repository_.healthy()) throw AuthError(503,"DATABASE_UNAVAILABLE");
            Json::Value body; body["status"] = "ok"; body["database"] = "ok";
            return response(200,body);
        }
        if (!path.starts_with("/api/v1/catalog")) throw AuthError(404,"NOT_FOUND");
        auto original = request->getOriginalPath();
        if (original.empty()) original = path; // Constructed test requests.
        auto proof = security_.validate(request->getHeader("authorization"),request->getHeader("dpop"),verb,original);
        if (!repository_.consume(proof,clock_())) throw AuthError(401,"INVALID_DPOP_PROOF");
        if (verb == "GET") {
            if (path == "/api/v1/catalog") return response(200,repository_.snapshot());
            if (path == "/api/v1/catalog/menus") {
                Json::Value body; body["menus"] = repository_.snapshot()["menus"]; return response(200,body);
            }
            std::smatch match;
            if (std::regex_match(path,match,std::regex(R"(/api/v1/catalog/menus/([^/]+))"))) {
                int id = path_id(match[1]);
                if (!id) throw AuthError(404,"MENU_NOT_FOUND");
                auto catalog = repository_.snapshot(id);
                if (catalog["menus"].empty()) throw AuthError(404,"MENU_NOT_FOUND");
                Json::Value body; body["menu"] = catalog["menus"][0]; return response(200,body);
            }
        }
        if (path.starts_with("/api/v1/catalog/admin/") &&
            (verb == "POST" || verb == "PUT" || verb == "PATCH" || verb == "DELETE")) {
            auto body = verb == "DELETE" ? Json::Value(Json::objectValue) : json_body(request);
            auto reply = repository_.mutate(verb,path.substr(std::string("/api/v1/catalog/admin").size()),body);
            // El repositorio ya hizo COMMIT. Un fallo de broker no revierte ni
            // altera la respuesta; el publicador lo contiene.
            if (products_) for (const auto& product : reply.product_events)
                products_->publish(product);
            return response(reply.status,reply.body);
        }
        return error_response(404,"NOT_FOUND");
    } catch (const AuthError& e) { return error_response(e.status,e.what()); }
    catch (const std::exception&) { return error_response(500,"INTERNAL_ERROR"); }
}
}
