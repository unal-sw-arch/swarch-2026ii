#include "worker_pool.h"
#include <stdexcept>
namespace identity {
WorkerPool::WorkerPool(std::size_t size, std::size_t capacity) : capacity_(capacity) {
    if (!size || !capacity) throw std::invalid_argument("invalid worker pool");
    for (std::size_t i = 0; i < size; ++i) threads_.emplace_back([this] { run(); });
}
WorkerPool::~WorkerPool() {
    { std::lock_guard lock(mutex_); stopping_ = true; }
    ready_.notify_all();
    for (auto& thread : threads_) thread.join();
}
bool WorkerPool::submit(std::function<void()> job) {
    {
        std::lock_guard lock(mutex_);
        if (stopping_ || jobs_.size() >= capacity_) return false;
        jobs_.push_back(std::move(job));
    }
    ready_.notify_one();
    return true;
}
void WorkerPool::run() {
    for (;;) {
        std::function<void()> job;
        {
            std::unique_lock lock(mutex_);
            ready_.wait(lock, [this] { return stopping_ || !jobs_.empty(); });
            if (jobs_.empty() && stopping_) return;
            job = std::move(jobs_.front());
            jobs_.pop_front();
        }
        // HTTP jobs contain their own exception boundary.
        job();
    }
}
}
