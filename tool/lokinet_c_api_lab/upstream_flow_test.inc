// Lab-only instrumentation; deliberately uses no context, bootstrap or socket.
extern "C" int EXPORT
messenger_lokinet_lab_flow_test()
{
  struct Counters { int filters = 0, receives = 0, expires = 0; bool invalid = false; };
  Counters counters;
  const auto filter = +[](void* user, const lokinet_udp_flowinfo* flow, void** data, int* timeout) -> int {
    auto& c = *static_cast<Counters*>(user);
    ++c.filters;
    if (flow->remote_port != 24001 || flow->socket_id != 7)
      return EACCES;
    *data = user;
    *timeout = 30;
    return 0;
  };
  const auto recv = +[](const lokinet_udp_flowinfo* flow, const char* data, size_t size, void* user) {
    auto& c = *static_cast<Counters*>(user);
    ++c.receives;
    if (flow->remote_port != 24001 || flow->socket_id != 7 || size != 4 ||
        !data || data[0] != 't' || data[1] != 'e' || data[2] != 's' || data[3] != 't')
      c.invalid = true;
  };
  const auto expire = +[](const lokinet_udp_flowinfo*, void* user) {
    ++static_cast<Counters*>(user)->expires;
  };
  UDPHandler handler{7, llarp::net::port_t::from_host(uint16_t{24002}), filter, recv, expire, &counters, {}};
  const llarp::service::Address peer{std::string{"byyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy.loki"}};
  const auto packet = [](uint16_t port) {
    const char payload[] = "test";
    return llarp::net::IPPacket::UDP(
        llarp::nuint32_t{0}, llarp::net::port_t::from_host(port),
        llarp::nuint32_t{0}, llarp::net::port_t::from_host(uint16_t{24002}),
        llarp_buffer_t{reinterpret_cast<const uint8_t*>(payload), 4});
  };
  handler.HandlePacketFrom(peer, packet(24003));
  if (counters.filters != 1 || counters.receives != 0) return 1;
  handler.HandlePacketFrom(peer, packet(24001));
  if (counters.filters != 2 || counters.receives != 1 || counters.invalid) return 2;
  handler.HandlePacketFrom(peer, packet(24003));
  if (counters.filters != 2 || counters.receives != 1 || counters.invalid) return 3;
  handler.HandlePacketFrom(peer, packet(24001));
  if (counters.receives != 2 || counters.invalid) return 4;
  handler.KillAllFlows();
  if (counters.expires != 1) return 5;

  // Outbound establishment without a first packet must not expire on its first tick.
  lokinet_udp_flowinfo outbound{};
  outbound.socket_id = 7;
  outbound.remote_port = 24001;
  handler.AddFlow(peer, outbound, &counters, 30);
  handler.ExpireOldFlows();
  if (counters.expires != 1) return 6;
  handler.HandlePacketFrom(peer, packet(24001));
  if (counters.filters != 2 || counters.receives != 3 || counters.invalid) return 7;
  handler.KillAllFlows();
  if (counters.expires != 2) return 8;
  return 0;
}
