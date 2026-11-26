#include "http_controller.h"
#include "features/auth/crypto.h"
#include <algorithm>
#include <cctype>
#include <charconv>
namespace identity {
namespace {
constexpr const char* kBase = "/api/v1/identity/admin/employees";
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
std::string method(const drogon::HttpRequestPtr& request) {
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
Json::Value json_body(const drogon::HttpRequestPtr& request) {
    if (!json_content_type(request->getHeader("content-type")))
        throw AuthError(400, "INVALID_JSON");
    try { return strict_json(std::string(request->body())); }
    catch (const std::exception&) { throw AuthError(400, "INVALID_JSON"); }
}
Json::Value created(Employee employee) {
    Json::Value body;
    body["employee"] = employee_json(employee);
    return body;
}
// Returns false when the suffix is not exactly one positive decimal id.
bool parse_id(const std::string& suffix, int& id) {
    if (suffix.size() < 2 || suffix.front() != '/') return false;
    auto raw = suffix.substr(1);
    if (raw.empty() || raw.size() > 10 ||
        raw.find_first_not_of("0123456789") != std::string::npos) return false;
    auto [end, error] = std::from_chars(raw.data(), raw.data() + raw.size(), id);
    return error == std::errc{} && end == raw.data() + raw.size() && id > 0;
}
}
void EmployeeHttpController::register_routes() {
    drogon::app().registerHandlerViaRegex("/api/v1/identity/admin/employees.*",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) {
            dispatch(request, std::move(callback));
        }, {drogon::Get, drogon::Post, drogon::Patch, drogon::Delete});
}
void EmployeeHttpController::dispatch(const drogon::HttpRequestPtr& request, Callback callback) {
    if (!pool_.submit([this, request, callback] { callback(handle(request)); }))
        callback(error_response(503, "DATABASE_UNAVAILABLE"));
}
drogon::HttpResponsePtr EmployeeHttpController::handle(const drogon::HttpRequestPtr& request) {
    try {
        auto path = request->path(), verb = method(request);
        if (!path.starts_with(kBase)) throw AuthError(404, "NOT_FOUND");
        auto original = request->getOriginalPath();
        if (original.empty()) original = path;  // Constructed test requests.
        auto session = auth_.authenticate(request->getHeader("authorization"),
            request->getHeader("dpop"), request->getHeader("x-prometeo-client"),
            verb, original);
        require_admin(session.user.role);
        if (path == kBase) {
            if (verb == "GET") return json_response(200, employees_json(employees_.list()));
            if (verb == "POST") return create(request);
            throw AuthError(404, "NOT_FOUND");
        }
        int id = 0;
        if (!parse_id(path.substr(std::string(kBase).size()), id))
            throw AuthError(404, "EMPLOYEE_NOT_FOUND");
        if (verb == "PATCH") return update(request, id);
        if (verb == "DELETE") {
            employees_.deactivate(session.user.id, id);
            auto response = drogon::HttpResponse::newHttpResponse();
            response->setStatusCode(drogon::k204NoContent);
            response->addHeader("Cache-Control", "no-store");
            return response;
        }
        throw AuthError(404, "EMPLOYEE_NOT_FOUND");
    } catch (const AuthError& error) { return error_response(error.status, error.what()); }
    catch (const std::exception&) {
        // Never expose internal exception text, which may contain input.
        return error_response(500, "INTERNAL_ERROR");
    }
}
drogon::HttpResponsePtr EmployeeHttpController::create(const drogon::HttpRequestPtr& request) {
    auto body = json_body(request);
    return json_response(201, created(employees_.create(parse_employee_draft(body))));
}
drogon::HttpResponsePtr EmployeeHttpController::update(const drogon::HttpRequestPtr& request,
    int id) {
    auto body = json_body(request);
    return json_response(200, created(employees_.update(id, parse_employee_patch(body))));
}
}  // namespace identity
