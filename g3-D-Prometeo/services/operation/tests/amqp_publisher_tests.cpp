#include "features/events/amqp_publisher.h"
#include "features/events/domain.h"
#include <iostream>
using namespace operation;
int main() {
    try {
        bool rejected = false;
        try {
            AmqpEventPublisher invalid({"amqp://rabbitmq:5671", "user", "secret", "/ca"});
        } catch (const std::invalid_argument&) { rejected = true; }
        if (!rejected) return 1;

        // An unavailable transport is contained: publishing never throws and
        // the caller keeps its committed result. No broker is contacted.
        AmqpEventPublisher publisher({
            "amqps://127.0.0.1:1", "prometeo_operation_publisher",
            "0123456789abcdef0123456789abcdef", "/tmp/opencode/p4-events/missing-ca.crt"});
        Json::Value fields;
        fields["x"] = 1;
        auto event = operation_event(1, 2, 1, 1, "table.updated", 3, fields, 1700000000);
        publisher.publish(event);
        publisher.publish(event);
        std::cout << "publisher passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
