//! Android context and protected-store lifecycle probe, not a shipped provider.
#![cfg(target_os = "android")]
mod media;
use jni::{EnvUnowned, objects::{JObject, JClass, JString}, sys::jint};
use std::sync::Arc;
use veilid_core::{VeilidConfig, api_startup_json, veilid_core_setup_android};

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_meshchat_veilidlab_RuntimeProbe_setup(
    env: EnvUnowned, _class: JClass, context: JObject,
) {
    veilid_core_setup_android(env, context);
}

async fn check(dir: &str, phase: jint) -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let mut cfg = VeilidConfig::new("MessengerVeilidAndroidLab", "runtime", "org.meshchat", Some(dir), None);
    cfg.protected_store.always_use_insecure_storage = false;
    cfg.protected_store.allow_insecure_fallback = false;
    // Do not attach in this probe: network readiness is independently tested.
    let api = api_startup_json(Arc::new(|_| {}), serde_json::to_string(&cfg)?).await?;
    let key = "messenger_android_lab_marker".to_string();
    let marker = b"disposable Android protected store fixture".to_vec();
    let result = async {
        match phase {
            1 => {
                if api.load_user_secret(key.clone()).await?.is_some() {
                    return Err(std::io::Error::other("unexpected preexisting test secret").into());
                }
                api.save_user_secret(key.clone(), marker.clone()).await?;
                if api.load_user_secret(key).await? != Some(marker) {
                    return Err(std::io::Error::other("secure store write/read mismatch").into());
                }
            }
            2 => {
                if api.load_user_secret(key.clone()).await? != Some(marker) {
                    return Err(std::io::Error::other("secure store process restart mismatch").into());
                }
                api.remove_user_secret(key.clone()).await?;
                if api.load_user_secret(key).await?.is_some() {
                    return Err(std::io::Error::other("secure store removal mismatch").into());
                }
            }
            3 => {
                if api.load_user_secret(key).await?.is_some() {
                    return Err(std::io::Error::other("secure store removal not durable").into());
                }
            }
            _ => return Err(std::io::Error::other("invalid fixture phase").into()),
        }
        Ok(())
    }.await;
    api.shutdown().await;
    result
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_meshchat_veilidlab_RuntimeProbe_check<'local>(
    mut env: EnvUnowned<'local>, _class: JClass<'local>, dir: JString<'local>, phase: jint,
) -> JString<'local> {
    env.with_env(|env| -> jni::errors::Result<JString> {
        let path = dir.try_to_string(env)?;
        let runtime = match tokio::runtime::Builder::new_multi_thread().enable_all().build() {
            Ok(runtime) => runtime,
            Err(e) => return JString::from_str(env, format!("runtime creation: {e}")),
        };
        // Disposable fixture contains no user data. Report exact failure for diagnosis.
        let status = if phase == 4 {
            match runtime.block_on(media::check(&path)) {
                Ok(metrics) => metrics,
                Err(e) => format!("native private media: {e}"),
            }
        } else {
            match runtime.block_on(check(&path, phase)) {
                Ok(()) => "ok".to_string(),
                Err(e) => format!("native secure lifecycle: {e}"),
            }
        };
        JString::from_str(env, status)
    }).resolve::<jni::errors::ThrowRuntimeExAndDefault>()
}
