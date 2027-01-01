// Build/link-only probe for upstream's experimental embedded C++ API.
// This library is never packaged in Messenger and must not be loaded or run
// by the app. In particular, callback registration is not route verification.
#include <lokinet.hpp>
#include <string>

// Keep references to the constructor, callbacks, UDP mapping and destructor
// in the shared object so the linker checks their full native dependencies.
extern "C" __attribute__((visibility("default"))) int
messenger_lokinet_probe_link(const char* config, const char* peer) {
  if (!config || !peer) return -1;
  try {
    lokinet::Lokinet probe{std::string{config}};
    probe.on_connected([] {}, true);
    probe.on_disconnected([] {}, true);
    probe.establish_udp(peer, 1, [](lokinet::tunnel_info) {}, [](std::string) {});
    return 0;
  } catch (...) {
    return -1;
  }
}
