#include "features/auth/replay_guard.h"
#include <iostream>

using namespace realtime;

namespace {
void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}
}

int main() {
    try {
        Timestamp now = 1700000000;
        ReplayGuard guard([&] { return now; }, 60);
        ValidatedProof proof{"jkt-a", "jti-a", now + 60};
        check(guard.consume(proof), "first proof must pass");
        check(!guard.consume(proof), "same jkt/jti must be rejected");
        check(guard.consume({"jkt-b", "jti-a", now + 60}), "same jti with another key must pass");
        check(guard.consume({"jkt-a", "jti-b", now + 60}), "same key with another jti must pass");

        now += 120;
        // The old entry expires at proof end plus margin (60), so it is purged.
        check(guard.consume({"jkt-a", "jti-a", now + 60}), "expired entry must be purged");

        ReplayGuard bounded([&] { return now; }, 0, 2);
        check(bounded.consume({"jkt", "one", now + 60}), "bounded first");
        check(bounded.consume({"jkt", "two", now + 60}), "bounded second");
        check(!bounded.consume({"jkt", "three", now + 60}), "capacity must fail closed");

        std::cout << "replay passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
