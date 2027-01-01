mod media;
use jni::{EnvUnowned, objects::{JObject, JClass}};
use veilid_core::veilid_core_setup_android;
use std::sync::atomic::{AtomicBool, Ordering};
static INITIALIZED: AtomicBool = AtomicBool::new(false);

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_meshchat_calls_PrivateRuntime_setup(
    env: EnvUnowned, _class: JClass, context: JObject,
) {
    veilid_core_setup_android(env, context);
    INITIALIZED.store(true, Ordering::Release);
}
