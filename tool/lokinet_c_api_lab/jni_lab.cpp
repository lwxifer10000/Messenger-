#include <jni.h>
#include <lokinet/lokinet_stream.h>
#include <cerrno>
#include "libmessenger_netstack_lab.h"

extern "C" int messenger_lokinet_lab_flow_test();
extern "C" int messenger_lokinet_lab_packet_platform_test();
extern "C" int messenger_lokinet_lab_packet_context_test(const char* directory);
extern "C" int messenger_lokinet_lab_netstack_bridge_test(int (*check)(int,int));
namespace messenger::lokinet_lab {
int gateSelfTest();
int packetChannelSelfTest();
}

extern "C" JNIEXPORT jint JNICALL
Java_org_meshchat_lokinetcapilab_LoadCheck_nativeSelfTest(JNIEnv* env, jclass, jstring directory) {
    const auto upstream = messenger_lokinet_lab_flow_test();
    if (upstream) return 100 + upstream;
    if (const auto gate = messenger::lokinet_lab::gateSelfTest()) return gate;
    if (const auto packet = messenger::lokinet_lab::packetChannelSelfTest()) return 200+packet;
    if (const auto platform = messenger_lokinet_lab_packet_platform_test()) return 300+platform;
    // Only check the real stream ABI's rejected null-context path. No network
    // context, listener, remote connection or exit is created.
    lokinet_stream_result result{};
    lokinet_outbound_stream(&result, "unused.invalid:1", "127.0.0.1:0", nullptr);
    if (result.error != EHOSTDOWN || result.local_port || result.stream_id) return 401;
    lokinet_close_stream(0, nullptr);
    if (const auto bridge = messenger_lokinet_lab_netstack_bridge_test(MessengerNetstackLabRoundtrip)) return 500+bridge;
    // The no-INTERNET probe only exercises rejection by the new C ABI.
    // The Linux test runs a real authenticated local listener and packet path.
    char invalid[] = "{}";
    char output[128]{};
    if (MessengerNetstackGatewayOpen(0,invalid,2,output,sizeof(output)) != 0 ||
        output[0] != '\0' || MessengerNetstackGatewayClose(1) == 0) return 603;
    if (!directory) return 601;
    const char* path = env->GetStringUTFChars(directory, nullptr);
    if (!path) return 602;
    const auto context = messenger_lokinet_lab_packet_context_test(path);
    env->ReleaseStringUTFChars(directory, path);
    if (context) return 610+context;
    return 0;
}
