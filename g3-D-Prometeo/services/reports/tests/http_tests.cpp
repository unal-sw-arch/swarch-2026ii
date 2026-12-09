#include "features/reports/http_controller.h"
#include "features/reports/repository.h"
#include "features/auth/crypto.h"
#include "fixtures.h"
#include <iostream>
#include <map>
using namespace reports;
class FakeRepository : public ReportRepository {
public:
    bool health = true;
    bool database_failure = false;
    bool internal_failure = false;
    int summary_calls = 0, sales_calls = 0, records = 0;
    int overview_calls = 0;
    int last_hall = 0, last_limit = 0, last_range = 0;
    Timestamp last_now = 0;
    std::string last_date, last_period;
    Json::Value summary_body;
    Json::Value sales_body;
    Json::Value overview_body;
    bool healthy() override { return health; }
    Json::Value summary(int hall_id, const std::string& date) override {
        ++summary_calls;
        last_hall = hall_id;
        last_date = date;
        if (database_failure) throw DatabaseError();
        if (internal_failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        return summary_body;
    }
    Json::Value sales(int hall_id, int limit) override {
        ++sales_calls;
        last_hall = hall_id;
        last_limit = limit;
        if (database_failure) throw DatabaseError();
        if (internal_failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        return sales_body;
    }
    Json::Value overview(const std::string& period, int range,
                         Timestamp now) override {
        ++overview_calls;
        last_period = period;
        last_range = range;
        last_now = now;
        if (database_failure) throw DatabaseError();
        if (internal_failure) throw std::runtime_error("SECRET MUST NOT ESCAPE");
        return overview_body;
    }
    void record_sale(const Sale&) override { ++records; }
};
int main() {
    try {
        fixture::Session session;
        auto now = [&] { return session.now; };
        Security security(session.public_key(), "test", "issuer",
                          "https://example.test", now, 60);
        FakeRepository repository;
        repository.summary_body = strict_json(R"({"hallId":1,"date":"2026-11-26",
            "orders":1,"total":8000,"tip":500,
            "payments":{"count":2,"total":8000,
                        "byMethod":{"cash":5000,"card":3000}},
            "topProducts":[]})");
        repository.sales_body = strict_json(R"({"hallId":1,"sales":[{
            "order":{"id":10},"total":8000,"tip":500,"totalPaid":8000,
            "payments":[{"method":"cash","amount":5000},
                        {"method":"card","amount":3000}]}]})");
        repository.overview_body = strict_json(R"({"period":"day","range":7,
            "salesToday":8000,"tipToday":500,"ordersToday":1,
            "averageTicket":8000,"points":[],
            "topProduct":null,"categories":[]})");
        WorkerPool workers(1, 1);
        HttpController controller(security, repository, workers, now);
        auto request = [](const std::string& path) {
            auto value = drogon::HttpRequest::newHttpRequest();
            value->setPath(path);
            return value;
        };
        auto expect = [&](const drogon::HttpRequestPtr& req, int status,
                          const std::string& code = {}) {
            auto response = controller.handle(req);
            if (response->statusCode() != status) return false;
            if (response->getHeader("cache-control") != "no-store") return false;
            if (!code.empty()) {
                auto body = strict_json(std::string(response->body()));
                if (body["error"].asString() != code) return false;
            }
            return true;
        };

        auto health = request("/health");
        if (!expect(health, 200)) return 1;
        if (strict_json(std::string(controller.handle(health)->body()))["status"] != "ok")
            return 1;
        repository.health = false;
        if (!expect(request("/health"), 503, "DATABASE_UNAVAILABLE")) return 1;
        repository.health = true;

        if (!expect(request("/api/v1/reports/summary"), 401, "INVALID_SESSION"))
            return 1;
        if (repository.summary_calls) return 1;

        auto token = session.token();
        auto authenticated = [&](const std::string& path, const std::string& verb,
                                 const std::map<std::string, std::string>& query = {}) {
            auto req = request(path);
            if (verb == "POST") req->setMethod(drogon::Post);
            for (const auto& [name, value] : query) req->setQueryParameter(name, value);
            req->addHeader("Authorization", "DPoP " + token);
            req->addHeader("DPoP", session.proof(token, verb, path));
            return req;
        };

        auto summary = authenticated("/api/v1/reports/summary", "GET", {{"hallId", "7"}});
        auto response = controller.handle(summary);
        if (response->statusCode() != 200) return 1;
        auto body = strict_json(std::string(response->body()));
        if (body["hallId"] != 1 || body["tip"] != 500 ||
            repository.last_hall != 7 ||
            repository.last_date != "2023-11-14")
            return 1;
        if (!expect(authenticated("/api/v1/reports/summary", "GET",
                                  {{"hallId", "7"}, {"date", "2026-11-26"}}), 200))
            return 1;
        if (repository.last_date != "2026-11-26") return 1;

        auto before = repository.summary_calls;
        if (!expect(authenticated("/api/v1/reports/summary", "GET"), 400, "INVALID_QUERY"))
            return 1;
        if (!expect(authenticated("/api/v1/reports/summary", "GET",
                                  {{"hallId", "0"}}), 400, "INVALID_QUERY"))
            return 1;
        if (!expect(authenticated("/api/v1/reports/summary", "GET",
                                  {{"hallId", "7"}, {"date", "2026-02-29"}}),
                    400, "INVALID_QUERY"))
            return 1;
        if (!expect(authenticated("/api/v1/reports/summary", "GET",
                                  {{"hallId", "7"}, {"limit", "2"}}),
                    400, "INVALID_QUERY"))
            return 1;
        if (repository.summary_calls != before) return 1;

        auto sales_response =
            controller.handle(authenticated("/api/v1/reports/sales", "GET",
                                            {{"hallId", "7"}}));
        if (sales_response->statusCode() != 200) return 1;
        if (strict_json(std::string(sales_response->body()))["sales"][0]["tip"] != 500)
            return 1;
        if (repository.last_limit != 50) return 1;
        if (!expect(authenticated("/api/v1/reports/sales", "GET",
                                  {{"hallId", "7"}, {"limit", "200"}}), 200))
            return 1;
        if (repository.last_limit != 200) return 1;
        if (!expect(authenticated("/api/v1/reports/sales", "GET",
                                  {{"hallId", "7"}, {"limit", "0"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/sales", "GET",
                                  {{"hallId", "7"}, {"limit", "201"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/sales", "GET",
                                  {{"hallId", "7"}, {"limit", "abc"}}),
                    400, "INVALID_QUERY"))
            return 1;

        auto overview_response =
            controller.handle(authenticated("/api/v1/reports/overview", "GET"));
        if (overview_response->statusCode() != 200) return 1;
        if (strict_json(std::string(overview_response->body()))["tipToday"] != 500)
            return 1;
        if (repository.last_period != "day" || repository.last_range != 7 ||
            repository.last_now != session.now)
            return 1;
        if (!expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "minute"}, {"range", "2"}}),
                    200))
            return 1;
        if (repository.last_period != "minute" || repository.last_range != 2)
            return 1;
        if (!expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "hour"}, {"range", "99"}}),
                    200))
            return 1;
        if (repository.last_period != "hour" || repository.last_range != 24)
            return 1;
        if (!expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "month"}}), 200) ||
            repository.last_range != 6)
            return 1;
        if (!expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "year"}, {"range", "10"}}),
                    200) ||
            repository.last_range != 10)
            return 1;
        auto overview_before = repository.overview_calls;
        if (!expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "week"}}), 400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "minute"}, {"range", "1"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "minute"}, {"range", "31"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "day"}, {"range", "1"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "day"}, {"range", "32"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "month"}, {"range", "25"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "year"}, {"range", "11"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "day"}, {"range", "abc"}}),
                    400, "INVALID_QUERY") ||
            !expect(authenticated("/api/v1/reports/overview", "GET",
                                  {{"period", "day"}, {"hallId", "1"}}),
                    400, "INVALID_QUERY"))
            return 1;
        if (repository.overview_calls != overview_before) return 1;
        try {
            reject_repeated_query("period=day&period=hour");
            return 1;
        } catch (const AuthError& error) {
            if (error.status != 400 ||
                error.what() != std::string("INVALID_QUERY"))
                return 1;
        }
        reject_repeated_query("period=day&range=7");

        if (!expect(authenticated("/api/v1/reports/other", "GET"), 404, "NOT_FOUND"))
            return 1;
        if (!expect(authenticated("/api/v1/reports", "GET"), 404, "NOT_FOUND"))
            return 1;
        if (!expect(authenticated("/api/v1/reports/sales", "POST",
                                  {{"hallId", "7"}}), 404, "NOT_FOUND"))
            return 1;

        auto wrong_path = request("/api/v1/reports/summary");
        wrong_path->setQueryParameter("hallId", "7");
        wrong_path->addHeader("Authorization", "DPoP " + token);
        wrong_path->addHeader("DPoP", session.proof(token, "GET", "/api/v1/catalog"));
        if (!expect(wrong_path, 401, "INVALID_DPOP_PROOF")) return 1;

        // No persistent anti-replay: the same proof may repeat a read.
        auto repeated = authenticated("/api/v1/reports/sales", "GET",
                                      {{"hallId", "7"}});
        if (!expect(repeated, 200) || !expect(repeated, 200)) return 1;

        repository.database_failure = true;
        if (!expect(authenticated("/api/v1/reports/summary", "GET",
                                  {{"hallId", "7"}}), 503, "DATABASE_UNAVAILABLE"))
            return 1;
        repository.database_failure = false;
        repository.internal_failure = true;
        auto failed = controller.handle(authenticated("/api/v1/reports/summary", "GET",
                                                      {{"hallId", "7"}}));
        if (failed->statusCode() != 500 ||
            std::string(failed->body()).find("SECRET") != std::string::npos)
            return 1;
        std::cout << "http passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
