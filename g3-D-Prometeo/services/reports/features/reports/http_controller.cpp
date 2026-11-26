#include "http_controller.h"
#include "domain.h"
#include <algorithm>
#include <cctype>
#include <set>
namespace reports {
void reject_repeated_query(const std::string& raw_query) {
    std::set<std::string> seen;
    std::size_t start = 0;
    while (start <= raw_query.size()) {
        auto end = raw_query.find('&', start);
        if (end == std::string::npos) end = raw_query.size();
        auto pair = raw_query.substr(start, end - start);
        auto separator = pair.find('=');
        auto name = drogon::utils::urlDecode(pair.substr(0, separator));
        if (!name.empty() && !seen.insert(name).second)
            throw AuthError(400, "INVALID_QUERY");
        if (end == raw_query.size()) break;
        start = end + 1;
    }
}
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
std::map<std::string, std::string> parameters(const drogon::HttpRequestPtr& request,
                                              const std::set<std::string>& allowed) {
    reject_repeated_query(request->getQuery());
    std::map<std::string, std::string> result;
    for (const auto& [name, value] : request->getParameters()) {
        if (!allowed.contains(name)) throw AuthError(400, "INVALID_QUERY");
        if (!result.emplace(name, value).second)
            throw AuthError(400, "INVALID_QUERY");
    }
    return result;
}
}
void HttpController::register_routes() {
    drogon::app().registerHandlerViaRegex("/api/v1/reports.*",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) {
            dispatch(request, std::move(callback));
        },
        {drogon::Get});
    drogon::app().registerHandler("/health",
        [this](const drogon::HttpRequestPtr& request, Callback&& callback) {
            dispatch(request, std::move(callback));
        },
        {drogon::Get});
    drogon::app().setDefaultHandler([](const drogon::HttpRequestPtr&,
                                        Callback&& callback) {
        callback(error_response(404, "NOT_FOUND"));
    });
}
void HttpController::dispatch(const drogon::HttpRequestPtr& request,
                              Callback callback) {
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
        if (!path.starts_with("/api/v1/reports")) throw AuthError(404, "NOT_FOUND");
        auto original = request->getOriginalPath();
        if (original.empty()) original = path;  // Constructed test requests.
        auto proof = security_.validate(request->getHeader("authorization"),
                                       request->getHeader("dpop"), verb, original);
        // Reads do not consume a persistent anti-replay record: this service
        // has no writes of its own and a repeated proof only repeats a read.
        (void)proof;
        if (verb != "GET") return error_response(404, "NOT_FOUND");
        if (path == "/api/v1/reports/overview") {
            auto query = parameters(request, {"period", "range"});
            std::string period = "day";
            if (auto found = query.find("period"); found != query.end())
                period = parse_overview_period(found->second);
            std::optional<std::string> raw_range;
            if (auto found = query.find("range"); found != query.end())
                raw_range = found->second;
            int range = parse_overview_range(period, raw_range);
            return response(200, repository_.overview(period, range, clock_()));
        }
        if (path == "/api/v1/reports/summary") {
            auto query = parameters(request, {"hallId", "date"});
            auto hall = query.find("hallId");
            if (hall == query.end()) throw AuthError(400, "INVALID_QUERY");
            int hall_id = parse_hall_id(hall->second);
            std::string date;
            if (auto found = query.find("date"); found != query.end()) {
                date = found->second;
            } else {
                date = utc_date(clock_());
            }
            if (!valid_date(date)) throw AuthError(400, "INVALID_QUERY");
            return response(200, repository_.summary(hall_id, date));
        }
        if (path == "/api/v1/reports/sales") {
            auto query = parameters(request, {"hallId", "limit"});
            auto hall = query.find("hallId");
            if (hall == query.end()) throw AuthError(400, "INVALID_QUERY");
            int hall_id = parse_hall_id(hall->second);
            int limit = 50;
            if (auto found = query.find("limit"); found != query.end())
                limit = parse_limit(found->second);
            return response(200, repository_.sales(hall_id, limit));
        }
        return error_response(404, "NOT_FOUND");
    } catch (const AuthError& error) {
        return error_response(error.status, error.what());
    } catch (const DatabaseError&) {
        return error_response(503, "DATABASE_UNAVAILABLE");
    } catch (const std::exception&) {
        return error_response(500, "INTERNAL_ERROR");
    }
}
}
