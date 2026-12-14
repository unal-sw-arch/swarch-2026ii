#pragma once
#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <thread>
#include <vector>
namespace operation {
class WorkerPool {
public:
    explicit WorkerPool(std::size_t size = 2, std::size_t capacity = 32);
    ~WorkerPool();
    bool submit(std::function<void()> job);
    WorkerPool(const WorkerPool&) = delete;
    WorkerPool& operator=(const WorkerPool&) = delete;
private:
    void run();
    std::mutex mutex_;
    std::condition_variable ready_;
    std::deque<std::function<void()>> jobs_;
    std::vector<std::thread> threads_;
    std::size_t capacity_;
    bool stopping_ = false;
};
}
