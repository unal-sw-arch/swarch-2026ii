#pragma once
#include "domain.h"
namespace identity {
class DpopVerifier {
public:
    DpopVerifier(Clock clock, Timestamp max_age) : clock_(std::move(clock)), max_age_(max_age) {}
    ValidatedProof validate(const std::string& proof, const std::string& method,
        const std::string& external_url, const std::optional<std::string>& token = {},
        const std::optional<std::string>& expected_jkt = {}) const;
private:
    Clock clock_;
    Timestamp max_age_;
};
}
