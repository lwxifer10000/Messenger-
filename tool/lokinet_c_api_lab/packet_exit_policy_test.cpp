#include "packet_exit_policy.hpp"
#include <cassert>
#include <iostream>

using namespace messenger::lokinet_lab;
int main(){
    constexpr uint32_t remote=0x09090909u;
    PacketExitPolicy policy{{RelayTarget{remote,853},RelayTarget{remote,5223}}};
    std::array<uint8_t,40> p{};
    p[0]=0x45;p[3]=40;p[6]=0x40;p[9]=6;p[32]=0x50;
    auto put32=[&](size_t i,uint32_t v){p[i]=v>>24;p[i+1]=v>>16;p[i+2]=v>>8;p[i+3]=v;};
    auto put16=[&](size_t i,uint16_t v){p[i]=v>>8;p[i+1]=v;};
    put32(12,kPrivateClientIPv4);put32(16,remote);put16(20,49152);put16(22,853);
    assert(policy.permits(p.data(),p.size(),true));
    assert(!policy.permits(p.data(),p.size(),false));
    put16(22,53);assert(!policy.permits(p.data(),p.size(),true));
    put16(22,5223);assert(policy.permits(p.data(),p.size(),true));
    put32(16,0x08080808);assert(!policy.permits(p.data(),p.size(),true));
    put32(16,remote);put32(12,0x7f000001);assert(!policy.permits(p.data(),p.size(),true));
    put32(12,kPrivateClientIPv4);p[9]=17;assert(!policy.permits(p.data(),p.size(),true));
    p[9]=6;p[0]=0x46;assert(!policy.permits(p.data(),p.size(),true));p[0]=0x45;
    put32(12,remote);put32(16,kPrivateClientIPv4);put16(20,853);put16(22,49152);
    assert(policy.permits(p.data(),p.size(),false));
    put32(16,0x0a4d0003);assert(!policy.permits(p.data(),p.size(),false));
    for(auto invalid:{0u,0x7f000001u,0x64400001u,0xa9fe0001u,0xc0a80001u,0xc0000201u,0xc6336401u,0xcb007101u,0xe0000001u,0xffffffffu}){
        assert(!publicIPv4(invalid));
        try{PacketExitPolicy bad{{RelayTarget{invalid,853}}};(void)bad;assert(false);}
        catch(const std::invalid_argument&){}
    }
    try{PacketExitPolicy bad{{RelayTarget{remote,0}}};(void)bad;assert(false);}
    catch(const std::invalid_argument&){}
    std::cout<<"packet-exit policy: exact TCP tuple / source, private and special IP rejection passed\n";
}
