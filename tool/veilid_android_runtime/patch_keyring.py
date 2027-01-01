"""Lab-only, fail-closed persistence fix against exact keyring-manager 0.10.0."""
from pathlib import Path
import shutil
import sys
import tomllib

original, patched = map(Path, sys.argv[1:])
assert tomllib.loads((original / "Cargo.toml").read_text())["package"]["version"] == "0.10.0"
if patched.exists():
    raise SystemExit("refuse to overwrite an existing patched source")
shutil.copytree(original, patched)
path = patched / "src/android.rs"
source = path.read_text()
old = 'let _ = jnienv.call_method(editor, jni_str!("apply"), jni_sig!("()V"), &[])?;'
if source.count(old) != 2:
    raise SystemExit("unexpected keyring source: require exact two async writes")
# commit() uses the same AndroidX encrypted preferences and Keystore; it
# waits for durable write and reports failure, rather than returning after
# scheduling an unacknowledged disk write. Both save and remove must do this.
new = '''let committed = jnienv.call_method(editor, jni_str!("commit"), jni_sig!("()Z"), &[])?.z()?;
            if !committed {
                err = Some(KeyringError::AndroidKeystoreError(
                    "encrypted preferences durable commit failed".to_string(),
                ));
                return Ok(());
            }'''
source = source.replace(old, new).replace(
    "Couldn't put apply changes to shared preferences",
    "Couldn't commit changes to shared preferences",
)
path.write_text(source)
print("Pinned Android keyring: save and remove require synchronous encrypted commit")
