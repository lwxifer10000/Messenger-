#pragma once
#include <atomic>
#include <future>
#include <utility>

namespace messenger::lokinet_lab {
// An upstream asynchronous completion may arrive late, twice, or never.
// A timed-out caller must never leave a callback referring to its stack.
// All callback copies own the same small heap state. Only the first result
// wins, including timeout/cancellation. No callback owns a caller/socket.
template <typename T> class BoundedResult {
    std::promise<T> _promise;
    std::atomic<bool> _settled{false};
public:
    std::future<T> future() { return _promise.get_future(); }
    bool settled() const noexcept { return _settled.load(std::memory_order_acquire); }
    bool finish(T result) {
        if (_settled.exchange(true, std::memory_order_acq_rel)) return false;
        _promise.set_value(std::move(result));
        return true;
    }
};
}
