#pragma once
#include <cstdint>
#include <atomic>
#include <thread>
inline std::atomic<bool> block_send{false}, sending{false};
#include <cstdlib>
#include <cstring>
struct lokinet_context {};
struct lokinet_udp_flowinfo {char remote_host[256];uint16_t remote_port;int socket_id;};
struct lokinet_udp_bind_result {int socket_id;};
using lokinet_udp_flow_filter=int(*)(void*,const lokinet_udp_flowinfo*,void**,int*);
using lokinet_udp_flow_recv_func=void(*)(const lokinet_udp_flowinfo*, const char*,size_t,void*);
using lokinet_udp_flow_timeout_func=void(*)(const lokinet_udp_flowinfo*,void*);
using lokinet_udp_create_flow_func=void(void*,void**,int*);
inline std::atomic<int> starts{0}, contexts{0};
inline void (*onWait)() = nullptr;
inline auto lokinet_context_new_in_dir(const char*){if (++contexts != 1) std::abort(); return new lokinet_context;}
inline void lokinet_context_free(lokinet_context*p){delete p; --contexts;}
inline int lokinet_context_start(lokinet_context*){++starts; return 0;}
inline int lokinet_wait_for_ready(int,lokinet_context*){if(onWait){onWait();return 1;} return 0;}
inline std::atomic<int> transient_status{0};
inline int lokinet_status(lokinet_context*){return transient_status.exchange(0);}
inline auto lokinet_address(lokinet_context*){return strdup("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbo.loki");}
inline lokinet_udp_flow_recv_func receive_cb;
inline void* arg;
inline int lokinet_udp_bind(int,lokinet_udp_flow_filter,lokinet_udp_flow_recv_func cb,lokinet_udp_flow_timeout_func,void* a,lokinet_udp_bind_result*r,lokinet_context*){r->socket_id=3;receive_cb=cb;arg=a;return 0;}
inline int lokinet_udp_establish(lokinet_udp_create_flow_func*,void*,lokinet_udp_flowinfo*,lokinet_context*){return 0;}
inline std::atomic<int> transient_send{0}, callbacks{0};
inline int lokinet_udp_flow_send(lokinet_udp_flowinfo*p,const uint8_t*d,size_t n,lokinet_context*){
 if(transient_send.load()>0){--transient_send;return ENETUNREACH;}
 if(block_send){sending=true;while(block_send)std::this_thread::yield();}receive_cb(p,(const char*)d,n,arg);++callbacks;return 0;}
inline void lokinet_udp_close(int,lokinet_context*){}
