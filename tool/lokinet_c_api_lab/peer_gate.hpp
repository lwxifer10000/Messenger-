#pragma once
#include <lokinet/lokinet_udp.h>

#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <cerrno>
#include <mutex>
#include <string_view>

namespace messenger::lokinet_lab {
// Lab guard only. An application must derive the peer and generation from
// authenticated signaling and validate media AEAD/replay protection separately.
// The guard never resolves names, creates sockets or forwards packets itself.
enum class Profile { performance, balanced, maximum_privacy };

inline constexpr size_t kAddressLength = 57;
inline constexpr size_t kMaxDatagram = 1200;
inline constexpr size_t kQueueDepth = 32;
inline constexpr int kFlowTimeout = 30;

inline bool canonicalPeer(std::string_view peer) noexcept {
    constexpr std::string_view alphabet = "ybndrfg8ejkmcpqxot1uwisza345h769";
    if (peer.size() != kAddressLength || peer.substr(52) != ".loki" ||
        (peer[51] != 'o' && peer[51] != 'y')) return false;
    bool nonzero = false;
    for (size_t i = 0; i < 52; ++i) {
        if (alphabet.find(peer[i]) == std::string_view::npos) return false;
        nonzero |= peer[i] != 'y';
    }
    return nonzero;
}

struct Datagram {
    std::array<uint8_t, kMaxDatagram> data{};
    size_t size = 0;
    uint64_t generation = 0;
};

class PeerGate {
public:
    PeerGate() = default;
    PeerGate(const PeerGate&) = delete;
    PeerGate& operator=(const PeerGate&) = delete;

    // Called only by the owning worker after authenticated signaling and bind.
    // The test uses synthetic authorization. No production authorization path
    // or cryptographic verification is implied by these boolean parameters.
    bool open(Profile profile, bool consent, bool authenticatedOffer,
              uint64_t generation, std::string_view peer,
              uint16_t port, int socket) {
        if (profile != Profile::balanced || !consent || !authenticatedOffer ||
            !generation || !canonicalPeer(peer) || !port || socket <= 0) return false;
        std::lock_guard<std::mutex> lock{mutex_};
        if (active_ || generation <= generation_) return false;
        std::memcpy(peer_.data(), peer.data(), peer.size());
        peer_[kAddressLength] = '\0';
        port_ = port;
        socket_ = socket;
        generation_ = generation;
        head_ = size_ = 0;
        active_ = true;
        return true;
    }

    // Callback path: never wait for a worker or invoke the blocking C ABI.
    bool accepts(uint64_t generation, const lokinet_udp_flowinfo* flow) noexcept {
        std::unique_lock<std::mutex> lock{mutex_, std::try_to_lock};
        return lock.owns_lock() && matches(generation, flow);
    }

    bool receive(uint64_t generation, const lokinet_udp_flowinfo* flow,
                 const char* data, size_t length) noexcept {
        if (!data || !length || length > kMaxDatagram) return false;
        std::unique_lock<std::mutex> lock{mutex_, std::try_to_lock};
        if (!lock.owns_lock() || !matches(generation, flow) || size_ == kQueueDepth)
            return false;
        auto& packet = queue_[(head_ + size_) % kQueueDepth];
        std::memcpy(packet.data.data(), data, length);
        packet.size = length;
        packet.generation = generation;
        ++size_;
        return true;
    }

    // Worker only. Queue is bounded and owned by this specific generation.
    bool queued(uint64_t generation) {
        std::lock_guard<std::mutex> lock{mutex_};
        return active_ && generation_ == generation && size_ > 0;
    }

    bool pop(uint64_t generation, Datagram& packet) {
        std::lock_guard<std::mutex> lock{mutex_};
        if (!active_ || generation_ != generation || !size_) return false;
        packet = queue_[head_];
        queue_[head_] = {};
        head_ = (head_ + 1) % kQueueDepth;
        --size_;
        return true;
    }

    // Worker only. Callback leases must outlive native close / event-loop
    // shutdown; do not free them just because this gate was closed.
    void close(uint64_t generation) {
        std::lock_guard<std::mutex> lock{mutex_};
        if (generation_ != generation) return;
        active_ = false;
        queue_ = {};
        head_ = size_ = 0;
        peer_ = {};
        port_ = 0;
        socket_ = 0;
    }

private:
    bool matches(uint64_t generation, const lokinet_udp_flowinfo* flow) const noexcept {
        return active_ && generation_ == generation && flow &&
            flow->socket_id == socket_ && flow->remote_port == port_ &&
            flow->remote_host[kAddressLength] == '\0' &&
            std::memcmp(flow->remote_host, peer_.data(), kAddressLength) == 0;
    }

    std::mutex mutex_;
    std::array<char, kAddressLength + 1> peer_{};
    std::array<Datagram, kQueueDepth> queue_{};
    size_t head_ = 0, size_ = 0;
    uint64_t generation_ = 0;
    uint16_t port_ = 0;
    int socket_ = 0;
    bool active_ = false;
};

// One immutable lease per upstream bind / generation. The C API may retain
// its pointer in a cached flow. No ownership transfers into C callbacks.
struct CallbackLease {
    PeerGate& gate;
    const uint64_t generation;
};

inline int incoming(void* user, const lokinet_udp_flowinfo* flow,
                    void** flowData, int* timeout) noexcept {
    if (!user || !flowData || !timeout) return EINVAL;
    *flowData = nullptr;
    auto& lease = *static_cast<CallbackLease*>(user);
    if (!lease.gate.accepts(lease.generation, flow)) return EACCES;
    *flowData = user;
    *timeout = kFlowTimeout;
    return 0;
}

inline void received(const lokinet_udp_flowinfo* flow, const char* data,
                     size_t length, void* flowData) noexcept {
    if (!flowData) return;
    auto& lease = *static_cast<CallbackLease*>(flowData);
    lease.gate.receive(lease.generation, flow, data, length);
}

inline void expired(const lokinet_udp_flowinfo*, void*) noexcept {
    // Non-owning pointer. Only the worker can retire the lease after teardown.
}

inline void outbound(void* user, void** flowData, int* timeout) noexcept {
    if (!flowData || !timeout) return;
    *flowData = user;
    *timeout = user ? kFlowTimeout : 1;
}

// Exact ABI signatures: these can be passed to bind/establish only after
// successful Android loading and real authenticated route verification.
inline constexpr lokinet_udp_flow_filter kFilter = incoming;
inline constexpr lokinet_udp_flow_recv_func kReceive = received;
inline constexpr lokinet_udp_flow_timeout_func kExpire = expired;
inline constexpr lokinet_udp_create_flow_func* kCreate = outbound;

} // namespace messenger::lokinet_lab
