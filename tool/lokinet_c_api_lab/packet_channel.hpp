#pragma once
// App-scoped packet transport: only AF_UNIX datagrams, no TUN, DNS, sockets
// to the internet, route alterations or VPN permission. One owner per side.
#include <array>
#include <cstddef>
#include <cstdint>
#include <cerrno>
#include <cstring>
#include <sys/socket.h>
#include <unistd.h>

namespace messenger::lokinet_lab {
inline constexpr size_t kPacketMtu = 1500;
enum class PacketSide : size_t { stack = 0, router = 1 };
enum class PacketResult { ok, wouldBlock, invalid, closed, ioError };

struct PacketBuffer {
    std::array<uint8_t, kPacketMtu> data{};
    size_t size = 0;
};

// Initial prototype deliberately supports unfragmented IPv4 only. A complete
// user-space TCP/DNS stack must still validate checksums, flows and destinations.
inline bool validPacket(const uint8_t* p, size_t n) noexcept {
    if (!p || n < 20 || n > kPacketMtu || (p[0] >> 4) != 4) return false;
    const size_t hdr = (p[0] & 15u) * 4u;
    if (hdr < 20 || hdr > n ||
        ((static_cast<size_t>(p[2]) << 8) | p[3]) != n) return false;
    // Drop reserved bit, more-fragments and nonzero fragment offset.
    if ((p[6] & 0xbfu) || p[7]) return false;
    const size_t payload = n - hdr;
    if (p[9] == 6) {
        if (payload < 20) return false;
        const size_t th = (p[hdr + 12] >> 4) * 4u;
        return th >= 20 && th <= payload;
    }
    if (p[9] == 17) {
        return payload >= 8 &&
            ((static_cast<size_t>(p[hdr + 4]) << 8) | p[hdr + 5]) == payload;
    }
    return p[9] == 1 && payload >= 8;
}

class PacketChannel {
public:
    PacketChannel() noexcept {
        if (::socketpair(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0, fd_) != 0) {
            fd_[0] = fd_[1] = -1;
        } else {
            // Bounded kernel buffer for short bursts. The OS may clamp
            // this size; never block the router loop or expand userspace.
            const int bytes=256*1024;
            for (auto fd:fd_) {
                (void)::setsockopt(fd,SOL_SOCKET,SO_SNDBUF,&bytes,sizeof(bytes));
                (void)::setsockopt(fd,SOL_SOCKET,SO_RCVBUF,&bytes,sizeof(bytes));
            }
        }
    }
    ~PacketChannel() {
        for (auto fd : fd_) if (fd >= 0) ::close(fd);
    }
    PacketChannel(const PacketChannel&) = delete;
    PacketChannel& operator=(const PacketChannel&) = delete;

    [[nodiscard]] bool ready() const noexcept { return fd_[0] >= 0 && fd_[1] >= 0; }
    [[nodiscard]] int pollFd(PacketSide side) const noexcept {
        return fd_[static_cast<size_t>(side)];
    }

    // Nonblocking, packet-preserving I/O. Backpressure drops a datagram
    // rather than blocking the overlay event loop or expanding a queue.
    PacketResult send(PacketSide side, const uint8_t* p, size_t n) noexcept {
        if (!ready()) return PacketResult::closed;
        if (!validPacket(p, n)) return PacketResult::invalid;
        auto r = ::send(pollFd(side), p, n, MSG_DONTWAIT | MSG_NOSIGNAL);
        if (r < 0) return classify();
        return static_cast<size_t>(r) == n ? PacketResult::ok : PacketResult::ioError;
    }

    PacketResult receive(PacketSide side, PacketBuffer& packet) noexcept {
        packet.size = 0;
        if (!ready()) return PacketResult::closed;
        iovec iov{packet.data.data(), packet.data.size()};
        msghdr msg{};
        msg.msg_iov = &iov;
        msg.msg_iovlen = 1;
        const auto n = ::recvmsg(pollFd(side), &msg, MSG_DONTWAIT);
        if (n < 0) return classify();
        if ((msg.msg_flags & (MSG_TRUNC | MSG_CTRUNC)) ||
            !validPacket(packet.data.data(), static_cast<size_t>(n))) return PacketResult::invalid;
        packet.size = static_cast<size_t>(n);
        return PacketResult::ok;
    }

private:
    static PacketResult classify() noexcept {
        return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR
            ? PacketResult::wouldBlock : PacketResult::ioError;
    }
    int fd_[2]{-1,-1};
};
} // namespace messenger::lokinet_lab
