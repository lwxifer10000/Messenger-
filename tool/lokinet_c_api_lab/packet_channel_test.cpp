#include "packet_channel.hpp"
#include <algorithm>
#include <fcntl.h>
#include <iostream>

namespace messenger::lokinet_lab {
static std::array<uint8_t, 32> makeUdpPacket() {
    // Structural IPv4/UDP test vector. Checksums are deliberately not asserted
    // by this transport-only channel; the eventual IP stack owns that check.
    std::array<uint8_t, 32> p{};
    p[0]=0x45; p[3]=32; p[6]=0x40; p[8]=64; p[9]=17;
    p[12]=10; p[15]=2; p[16]=192; p[17]=0; p[18]=2; p[19]=3;
    p[20]=0x13; p[21]=0x88; p[22]=0x14; p[23]=0x67;
    p[25]=12; p[28]='S'; p[29]='M'; p[30]='P'; p[31]='!';
    return p;
}
int packetChannelSelfTest() {
    using R = PacketResult;
    using S = PacketSide;
    int a, b;
    {
        PacketChannel ch;
        if (!ch.ready()) return 1;
        a=ch.pollFd(S::stack); b=ch.pollFd(S::router);
        if (a == b || a < 0 || b < 0) return 2;
        for (auto fd : {a,b}) {
            if (!(fcntl(fd, F_GETFD) & FD_CLOEXEC) || !(fcntl(fd, F_GETFL) & O_NONBLOCK)) return 3;
            sockaddr_storage addr{}; socklen_t len=sizeof(addr);
            if (getsockname(fd, reinterpret_cast<sockaddr*>(&addr), &len) || addr.ss_family != AF_UNIX) return 4;
        }
        auto p=makeUdpPacket(); PacketBuffer out;
        if (ch.receive(S::router, out) != R::wouldBlock || out.size) return 5;
        if (ch.send(S::stack,p.data(),p.size()) != R::ok ||
            ch.receive(S::router,out) != R::ok || out.size != p.size() ||
            !std::equal(p.begin(),p.end(),out.data.begin())) return 6;
        p[31]='?';
        if (ch.send(S::router,p.data(),p.size()) != R::ok ||
            ch.receive(S::stack,out) != R::ok || out.size != p.size() ||
            !std::equal(p.begin(),p.end(),out.data.begin())) return 7;
        auto bad=p; bad[0]=0x65;
        if (ch.send(S::stack,bad.data(),bad.size()) != R::invalid) return 8;
        bad=p; bad[3]=31;
        if (ch.send(S::stack,bad.data(),bad.size()) != R::invalid) return 9;
        bad=p; bad[6]=0x20;
        if (ch.send(S::stack,bad.data(),bad.size()) != R::invalid) return 10;
        bad=p; bad[25]=8;
        if (ch.send(S::stack,bad.data(),bad.size()) != R::invalid) return 11;
        if (ch.send(S::stack,p.data(),10) != R::invalid ||
            ch.send(S::stack,nullptr,p.size()) != R::invalid) return 12;
        // Test defensive RECEIVE checks even if a future component misuses its fd.
        std::array<uint8_t,kPacketMtu+1> tooBig{};
        if (::send(a,tooBig.data(),tooBig.size(),0) != static_cast<ssize_t>(tooBig.size()) ||
            ch.receive(S::router,out) != R::invalid || out.size) return 13;
        if (::send(a,bad.data(),bad.size(),0) != static_cast<ssize_t>(bad.size()) ||
            ch.receive(S::router,out) != R::invalid || out.size) return 14;
        // With no consumer the bounded kernel queue must eventually fill.
        size_t count=0;
        R r=R::ok;
        while (count < 65536 && (r=ch.send(S::stack,p.data(),p.size()))==R::ok) ++count;
        if (count==0 || count==65536 || r!=R::wouldBlock) return 15;
        for (size_t i=0;i<count;++i)
            if (ch.receive(S::router,out)!=R::ok || out.size!=p.size()) return 16;
        if (ch.receive(S::router,out)!=R::wouldBlock || out.size) return 17;
        if (ch.send(S::stack,p.data(),p.size())!=R::ok ||
            ch.receive(S::router,out)!=R::ok) return 18;
    }
    if (fcntl(a,F_GETFD)!=-1 || errno!=EBADF || fcntl(b,F_GETFD)!=-1 || errno!=EBADF) return 19;
    return 0;
}
} // namespace messenger::lokinet_lab

#ifndef LOKINET_LAB_JNI
int main() {
    const int code=messenger::lokinet_lab::packetChannelSelfTest();
    if (code) { std::cerr << "Packet channel failed: " << code << '\n'; return code; }
    std::cout << "19 app-scoped packet channel checks passed (AF_UNIX only)\n";
}
#endif
