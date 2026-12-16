"""Check an unpacked Android APK after apktool d -r (with DEX disassembly)."""
from pathlib import Path
import sys

def verify(root):
    folder = Path("io/github/nahida4479/ripplo/transport/lora")
    files = list(root.glob(f"smali*/{folder}/LoraSession.smali"))
    if len(files) != 1:
        raise ValueError(f"Expected one LoRa session, found {len(files)}")
    session = files[0].read_text()
    transport = files[0].with_name("LoraTransport.smali").read_text()
    for feature in ["nodeTimes", "radioHops", "->appPacket(", "->heartbeat(", "->textPacket(", "->snapshot(", "->receive("]:
        if feature not in session:
            raise ValueError(f"Missing radio feature {feature}")
    if "->addSurvey(Lorg/json/JSONObject;)V" not in transport:
        raise ValueError("Missing connection to the node survey")
    for feature in ["->sendText(", "LoraUsb;->open(", "LoraUsb;->request("]:
        if feature not in transport:
            raise ValueError(f"Missing Meshtastic integration {feature}")
    recovery = files[0].with_name("RadioRecovery.smali").read_text()
    for feature in ["->expireHandshake(", "->expedite(", "->failed(", "->elapsedRealtime("]:
        if feature not in transport:
            raise ValueError(f"Missing radio reconnection operation {feature}")
    for field in ['"retryAt"', '"lastIssue"', '"drops"', '"failures"']:
        if field not in recovery:
            raise ValueError(f"Missing radio diagnostics field {field}")
    for feature in ["->adapt(", "->bluetoothRestored(", "->pause(", " pauseConnection("]:
        if feature not in transport:
            raise ValueError(f"Missing radio power operation {feature}")
    for field in ['"reconnects"', '"searchProfile"', '"paused"']:
        if field not in recovery:
            raise ValueError(f"Missing recovery state {field}")
    scan = files[0].with_name("LoraScan.smali").read_text()
    if "->setDeviceAddress(" not in scan or "->setScanMode(" not in scan:
        raise ValueError("Missing selected-device BLE search or power control")
    plugin = (files[0].parents[2] / "bridge" / "RipploMeshPlugin.smali").read_text()
    if "loraPauseConnection" not in plugin:
        raise ValueError("Missing radio pause bridge")
    history = files[0].with_name("RadioHistory.smali").read_text()
    for feature in ["Shared;->seal(", "Shared;->open("]:
        if feature not in history:
            raise ValueError(f"Missing encrypted radio storage operation {feature}")
    for feature in ["->restore(", "->retry(", "->positionBytes("]:
        if feature not in session:
            raise ValueError(f"Missing radio history or GPS operation {feature}")
    for feature in ["->pumpPhoto(", "->nextPhoto(", "->photoWritten(", "PhotoPacer;->take("]:
        if feature not in session:
            raise ValueError(f"Missing photo operation {feature}")
    alerts = files[0].with_name("RadioAlerts.smali").read_text()
    for feature in ["->permits(", "->radioEnabled(", "Notifier;->radio(", "AlertPacer;->allow("]:
        if feature not in alerts:
            raise ValueError(f"Missing radio alert operation {feature}")
    notifier = (files[0].parents[2] / "platform" / "Notifier.smali").read_text()
    if "messenger.radio" not in notifier or "meshtastic" not in notifier:
        raise ValueError("Radio notification intent or channel missing")
    editor = files[0].with_name("ChannelEditor.smali").read_text()
    for feature in ["->readChannel(", "->reviseSecondary(", "->writeChannel(", "->channelReply("]:
        if feature not in editor:
            raise ValueError(f"Missing explicit channel editor operation {feature}")
    for path in files[0].parent.glob("*.smali"):
        content = path.read_text()
        if "->writeChannel(" in content and path.name != "ChannelEditor.smali":
            raise ValueError(f"Unexpected channel write outside editor in {path.name}")
        for method in ["->adminSetLora(", "->adminGetLora(", "->enforce("]:
            if method in content:
                raise ValueError(f"Unexpected radio configuration call in {path.name}: {method}")
    print("Radio survey present, no automatic LoRa administration calls in transport.")

if __name__ == "__main__":
    verify(Path(sys.argv[1]))
