#pragma once
#include <string>

namespace realtime {
enum class ClientMessageType { ping, subscribe, unsubscribe, invalid, unknown };

struct ClientMessage {
    ClientMessageType type = ClientMessageType::invalid;
    int hall_id = 0;
    const char* error = "INVALID_MESSAGE";
};

// Strict text-protocol parser. Unknown types are distinguished from malformed
// known types; binary frames are rejected by the controller before this point.
ClientMessage parse_client_message(const std::string& body);
}
