"""Check the source manifest, or a decoded merged manifest and its signed APK."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile

ANDROID = "{http://schemas.android.com/apk/res/android}"
BLOCKED = {
    "READ_SMS", "SEND_SMS", "WRITE_SMS", "RECEIVE_SMS", "RECEIVE_MMS",
    "RECEIVE_WAP_PUSH", "BROADCAST_SMS", "BROADCAST_WAP_PUSH", "READ_PHONE_STATE",
    "READ_PHONE_NUMBERS", "CALL_PHONE", "READ_CALL_LOG", "WRITE_CALL_LOG",
    "SEND_RESPOND_VIA_MESSAGE", "READ_CONTACTS", "WRITE_CONTACTS",
}


def check_manifest(path):
    root = ET.parse(path).getroot()
    for element in root.iter():
        name = element.get(ANDROID + "name", "")
        if name == "com.google.android.gms.metadata.ModuleDependencies":
            if element.get("{http://schemas.android.com/tools}node") != "remove":
                raise ValueError("Unexpected Google Play module dependency")
        if name.startswith("android.permission.") and name.split(".")[-1] in BLOCKED:
            raise ValueError(name)
        if name.startswith(("android.provider.Telephony.", "android.hardware.telephony")) or ".sms." in name:
            raise ValueError(name)
        if name.startswith("android.intent.action.") and name.split(".")[-1] in {
            "SENDTO", "RESPOND_VIA_MESSAGE", "DIAL", "CALL", "CALL_PRIVILEGED"
        }:
            raise ValueError(name)
        if element.get(ANDROID + "scheme", "").lower() in {"sms", "smsto", "mms", "mmsto", "tel"}:
            raise ValueError(ET.tostring(element))
        if element.get(ANDROID + "mimeType") == "application/vnd.wap.mms-message":
            raise ValueError("MMS delivery")
    print("No carrier or contacts integration in", path)


def check_apk(path):
    forbidden = (
        b"Landroid/telephony/SmsManager;", b"Landroid/telephony/SmsMessage;",
        b"Landroid/provider/Telephony$Sms;", b"Landroid/provider/ContactsContract",
        b"android.app.role.SMS", b"android.intent.action.DIAL", b"android.intent.action.CALL",
        b"Lio/github/nahida4479/ripplo/sms/", b"SimActions;", b"SmsBridge;",
        b"messenger/sim\x00", b"messenger/sms\x00", b"pickPhone", b"pickCard", b"saveCard",
        b"openPendingSms", b"simCallOffer", b"smsSetupHint", b"smsAutoHint",
    )
    with ZipFile(path) as archive:
        for name in archive.namelist():
            if name.endswith((".dex", "/libapp.so")):
                data = archive.read(name)
                for marker in forbidden:
                    if marker in data:
                        raise ValueError((name, marker))
    print("No carrier or address-book components in", path)


if __name__ == "__main__":
    check_manifest(sys.argv[1] if len(sys.argv) > 1 else "android/app/src/main/AndroidManifest.xml")
    if len(sys.argv) > 2:
        check_apk(sys.argv[2])
