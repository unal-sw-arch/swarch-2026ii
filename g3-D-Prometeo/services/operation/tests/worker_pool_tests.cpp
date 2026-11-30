#include "worker_pool.h"
#include <future>
#include <iostream>
using namespace operation;
int main() {
    std::promise<void> started, release, queued;
    auto released = release.get_future().share();
    WorkerPool pool(1,1);
    if (!pool.submit([&] { started.set_value(); released.wait(); })) return 1;
    started.get_future().wait();
    if (!pool.submit([&] { queued.set_value(); })) return 1;
    bool bounded = !pool.submit([] {});
    release.set_value();
    queued.get_future().wait();
    if (!bounded) return 1;
    std::cout << "pool passed: queue rejects saturation\n";
}
