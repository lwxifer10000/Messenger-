"""Check both source and decoded Android manifests for default SMS integration."""
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

ANDROID = "{http://schemas.android.com/apk/res/android}"
BASE = "io.github.nahida4479.ripplo"
SMS = BASE + ".sms."
SCHEMES = {"sms", "smsto", "mms", "mmsto"}


def validate(path):
    root = ET.parse(path).getroot()
    permissions = {child.get(ANDROID + "name") for child in root.findall("uses-permission")}
    for name in ("SEND_SMS", "READ_SMS", "RECEIVE_SMS", "WRITE_SMS", "RECEIVE_MMS",
                 "RECEIVE_WAP_PUSH", "READ_PHONE_STATE", "READ_CONTACTS"):
        assert "android.permission." + name in permissions, name
    for name in ("CALL_PHONE", "WRITE_CONTACTS", "READ_CALL_LOG"):
        assert "android.permission." + name not in permissions, name
    app = root.find("application")
    assert app is not None

    def component(kind, name, exported, permission=None, action=None):
        target, = [e for e in app.findall(kind) if e.get(ANDROID + "name") in
                   (name, name.removeprefix(BASE))]
        assert target.get(ANDROID + "exported") == exported, name
        assert target.get(ANDROID + "permission") == permission, name
        if action is None:
            return
        matched, = [f for f in target.findall("intent-filter") if action in
                    {a.get(ANDROID + "name") for a in f.findall("action")}]
        return matched

    component("receiver", SMS + "SmsInboxReceiver", "true",
              "android.permission.BROADCAST_SMS", "android.provider.Telephony.SMS_DELIVER")
    wap = component("receiver", SMS + "MmsNoticeReceiver", "true",
                    "android.permission.BROADCAST_WAP_PUSH", "android.provider.Telephony.WAP_PUSH_DELIVER")
    assert wap.find("data").get(ANDROID + "mimeType") == "application/vnd.wap.mms-message"
    component("receiver", SMS + "SmsResultReceiver", "false")
    component("receiver", SMS + "MmsResultReceiver", "false")
    compose = component("activity", BASE + ".MainActivity", "true",
                        action="android.intent.action.SENDTO")
    quick = component("service", SMS + "SmsResponseService", "true",
                      "android.permission.SEND_RESPOND_VIA_MESSAGE", "android.intent.action.RESPOND_VIA_MESSAGE")
    for entry in (quick, compose):
        assert {e.get(ANDROID + "scheme") for e in entry.findall("data")} == SCHEMES
        assert "android.intent.category.DEFAULT" in {e.get(ANDROID + "name") for e in entry.findall("category")}
    print("SMS manifest OK", path)


if __name__ == "__main__":
    validate(Path("android/app/src/main/AndroidManifest.xml"))
    for filename in sys.argv[1:]:
        validate(Path(filename))
