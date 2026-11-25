#pragma once
#include "domain.h"
namespace identity {
class AccessTokens {
public:
    AccessTokens(std::string private_pem, std::string key_id, std::string issuer, Clock clock);
    std::string issue(const User& user, Client client, const std::string& jkt,
        const std::string& sid) const;
    Session verify(const std::string& token, Client client) const;
    Json::Value jwks() const;
private:
    std::string private_pem_, public_pem_, key_id_, issuer_;
    Json::Value jwk_;
    Clock clock_;
};
}
