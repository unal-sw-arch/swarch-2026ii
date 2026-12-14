#pragma once
#include "domain.h"
namespace realtime {
class DpopVerifier {
public:
    DpopVerifier(Clock clock, Timestamp max_age)
        : clock_(std::move(clock)), max_age_(max_age) {}
    // Validates an ES256 proof bound to the presented access token. The caller
    // supplies the exact external WSS URL, including the configured path.
    ValidatedProof validate(const std::string& proof, const std::string& method,
        const std::string& external_url, const std::string& token,
        const std::string& expected_jkt) const;
private:
    Clock clock_;
    Timestamp max_age_;
};
}
