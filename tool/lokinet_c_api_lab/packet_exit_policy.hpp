#pragma once
#include "packet_channel.hpp"
#include <algorithm>
#include <stdexcept>
#include <vector>

namespace messenger::lokinet_lab {
// Network byte order represented as a host integer (0x0a4d0002 = 10.77.0.2).
inline constexpr uint32_t kPrivateClientIPv4 = 0x0a4d0002u;
struct RelayTarget {
    uint32_t ip;
    uint16_t port;
    bool operator==(const RelayTarget& other) const noexcept {
        return ip==other.ip && port==other.port;
    }
};
inline bool publicIPv4(uint32_t ip) noexcept {
    const auto a=ip>>24, b=(ip>>16)&255u, c=(ip>>8)&255u;
    return a!=0 && a!=10 && a!=127 && a<224 &&
        !(a==100 && b>=64 && b<=127) && !(a==169 && b==254) &&
        !(a==172 && b>=16 && b<=31) && !(a==192 && b==168) &&
        !(a==192 && b==0 && (c==0 || c==2)) &&
        !(a==192 && b==88 && c==99) &&
        !(a==198 && (b==18 || b==19 || (b==51 && c==100))) &&
        !(a==203 && b==0 && c==113);
}
inline uint32_t read32(const uint8_t* p) noexcept {
    return (uint32_t{p[0]}<<24)|(uint32_t{p[1]}<<16)|(uint32_t{p[2]}<<8)|p[3];
}
inline uint16_t read16(const uint8_t* p) noexcept {
    return static_cast<uint16_t>((uint16_t{p[0]}<<8)|p[1]);
}

// Immutable allowlist for one route generation. No wildcard addresses,
// default route, UDP, IPv6, local DNS, IP options or non-client source IP.
// The userspace TCP stack also checks sequence numbers and checksums.
class PacketExitPolicy {
    std::vector<RelayTarget> targets_;
public:
    explicit PacketExitPolicy(std::vector<RelayTarget> targets):targets_{std::move(targets)}{
        if(targets_.empty()||targets_.size()>256)throw std::invalid_argument("invalid relay allowlist");
        for(const auto& t:targets_)
            if(!publicIPv4(t.ip)||t.port==0)throw std::invalid_argument("disallowed relay address/port");
    }
    const std::vector<RelayTarget>& targets() const noexcept {return targets_;}
    bool permits(const uint8_t* p,size_t n,bool outbound) const noexcept {
        if(!validPacket(p,n)||p[0]!=0x45||p[9]!=6||n>1400)return false;
        const auto src=read32(p+12),dst=read32(p+16);
        const auto sport=read16(p+20),dport=read16(p+22);
        if(!sport||!dport)return false;
        if(outbound?src!=kPrivateClientIPv4:dst!=kPrivateClientIPv4)return false;
        const RelayTarget target=outbound?RelayTarget{dst,dport}:RelayTarget{src,sport};
        return std::find(targets_.begin(),targets_.end(),target)!=targets_.end();
    }
};
} // namespace messenger::lokinet_lab
