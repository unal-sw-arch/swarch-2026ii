#pragma once
#include "domain.h"
namespace operation {
class Security {
public:
    Security(std::string public_key, std::string kid, std::string issuer,
        std::string origin, Clock clock, Timestamp max_age);
    ValidatedProof validate(const std::string& authorization, const std::string& proof,
        const std::string& method, const std::string& original_path) const;
private:
    std::string public_key_, kid_, issuer_, origin_;
    Clock clock_;
    Timestamp max_age_;
};
}  // namespace operation
