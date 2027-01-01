// Build/link-only probe for upstream's experimental embedded C++ API.
// This library is never packaged or loaded by Messenger. Only a separate
// no-INTERNET laboratory APK may load it for an Android linker smoke test.
// The link probe below is never invoked; it would start a network context.
#include <jni.h>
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

// Deliberately pure: no session, socket, daemon, VPN, configuration or key.
// The laboratory instrumentation calls only this after System.loadLibrary.
extern "C" JNIEXPORT jint JNICALL
Java_org_meshchat_lokinetprobe_LoadCheck_nativeMarker(JNIEnv*, jclass) {
  return 241;
}
