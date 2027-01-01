#include "peer_gate.hpp"

#include <algorithm>
#include <iostream>
#include <string>

namespace messenger::lokinet_lab {
int gateSelfTest() {
    // Canonical z-base-32 encoded 32-byte synthetic address, never used online.
    const std::string peer = "b" + std::string(51, 'y') + ".loki";
    const std::string other = "d" + std::string(51, 'y') + ".loki";
    const char payload[] = "lab frame";
    PeerGate gate;
    auto flow = lokinet_udp_flowinfo{};
    std::memcpy(flow.remote_host, peer.c_str(), peer.size() + 1);
    flow.remote_port = 24001;
    flow.socket_id = 7;

    if (!canonicalPeer(peer) || canonicalPeer(other + ".loki") ||
        canonicalPeer("127.0.0.1") || canonicalPeer(std::string(52, 'y') + ".loki") ||
        canonicalPeer(std::string(52, 'b') + ".loki") || canonicalPeer("b" + std::string(51, 'y') + ".snode"))
        return 1;
    if (gate.open(Profile::maximum_privacy, true, true, 1, peer, 24001, 7) ||
        gate.open(Profile::performance, true, true, 1, peer, 24001, 7) ||
        gate.open(Profile::balanced, false, true, 1, peer, 24001, 7) ||
        gate.open(Profile::balanced, true, false, 1, peer, 24001, 7) ||
        gate.open(Profile::balanced, true, true, 1, peer, 0, 7) ||
        gate.open(Profile::balanced, true, true, 1, peer, 24001, 0))
        return 2;
    if (!gate.open(Profile::balanced, true, true, 1, peer, 24001, 7) ||
        gate.open(Profile::balanced, true, true, 2, peer, 24001, 7))
        return 3;
    CallbackLease lease{gate, 1};
    void* data = nullptr;
    int timeout = 0;
    auto wrong = flow;
    wrong.remote_port++;
    if (kFilter(&lease, &wrong, &data, &timeout) == 0 || data) return 4;
    wrong = flow;
    wrong.socket_id++;
    if (kFilter(&lease, &wrong, &data, &timeout) == 0 || data) return 5;
    wrong = flow;
    std::memcpy(wrong.remote_host, other.c_str(), other.size()+1);
    if (kFilter(&lease, &wrong, &data, &timeout) == 0 || data) return 6;
    wrong = flow;
    wrong.remote_host[kAddressLength] = 'x';
    if (kFilter(&lease, &wrong, &data, &timeout) == 0 || data) return 7;
    if (kFilter(&lease, &flow, &data, &timeout) || data != &lease || timeout != kFlowTimeout)
        return 8;
    Datagram packet;
    kReceive(&wrong, payload, sizeof(payload), data);
    if (gate.pop(1, packet)) return 9;
    if (gate.receive(1, &flow, nullptr, 1) || gate.receive(1, &flow, payload, 0) ||
        gate.receive(1, &flow, payload, kMaxDatagram + 1))
        return 10;
    for (size_t i = 0; i < kQueueDepth; ++i)
        if (!gate.receive(1, &flow, payload, sizeof(payload))) return 11;
    if (gate.receive(1, &flow, payload, sizeof(payload))) return 12;
    for (size_t i = 0; i < kQueueDepth; ++i) {
        if (!gate.pop(1, packet) || packet.generation != 1 || packet.size != sizeof(payload) ||
            std::memcmp(packet.data.data(), payload, sizeof(payload))) return 13;
    }
    if (gate.pop(1, packet)) return 14;
    if (!gate.receive(1, &flow, payload, sizeof(payload))) return 15;
    gate.close(1);
    kReceive(&flow, payload, sizeof(payload), data);
    if (gate.pop(1, packet) || gate.accepts(1, &flow) ||
        gate.open(Profile::balanced, true, true, 1, peer, 24001, 7)) return 16;
    if (!gate.open(Profile::balanced, true, true, 2, peer, 24001, 7)) return 17;
    CallbackLease next{gate, 2};
    // A cached callback from the previous call cannot access the new queue.
    kReceive(&flow, payload, sizeof(payload), &lease);
    gate.close(1);
    if (gate.pop(2, packet) || !gate.accepts(2, &flow)) return 18;
    kCreate(&next, &data, &timeout);
    if (data != &next || timeout != kFlowTimeout) return 19;
    kReceive(&flow, payload, sizeof(payload), data);
    if (!gate.pop(2, packet) || packet.generation != 2) return 20;
    kExpire(&flow, data);
    gate.close(2);
    return 0;
}
} // namespace messenger::lokinet_lab

#ifndef LOKINET_LAB_JNI
int main() {
    const int result = messenger::lokinet_lab::gateSelfTest();
    if (result) {
        std::cerr << "Gate check failed: " << result << '\n';
        return result;
    }
    std::cout << "20 peer gate checks passed (no network context)" << std::endl;
}
#endif
