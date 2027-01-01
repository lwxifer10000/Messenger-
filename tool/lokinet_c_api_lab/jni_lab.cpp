#include <jni.h>
extern "C" int messenger_lokinet_lab_flow_test();
namespace messenger::lokinet_lab { int gateSelfTest(); }

extern "C" JNIEXPORT jint JNICALL
Java_org_meshchat_lokinetcapilab_LoadCheck_nativeSelfTest(JNIEnv*, jclass) {
    const auto upstream = messenger_lokinet_lab_flow_test();
    return upstream ? 100 + upstream : messenger::lokinet_lab::gateSelfTest();
}
