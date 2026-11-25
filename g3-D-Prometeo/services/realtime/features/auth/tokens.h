#pragma once
#include "domain.h"
namespace realtime {
// Verifies the RS256 access token issued by identity. It never issues tokens.
class Tokens {
public:
    Tokens(std::string public_pem, std::string key_id, std::string issuer, Clock clock);
    AccessSession verify(const std::string& token) const;
private:
    std::string public_pem_, key_id_, issuer_;
    Clock clock_;
};
}
