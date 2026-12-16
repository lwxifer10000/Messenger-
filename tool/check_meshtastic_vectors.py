"""Cross-check JVM fixtures with meshtastic==2.7.11 in a separate Python environment.

No serial, BLE or network connection is opened. Run from the repository root.
"""
from pathlib import Path
from meshtastic.protobuf import mesh_pb2 as mesh, telemetry_pb2 as tele

test = Path("android/app/src/test/java/io/github/nahida4479/ripplo/transport/lora/RadioInteropTest.kt").read_text(encoding="utf-8")


def show(name, message):
    encoded = message.SerializeToString().hex()
    if f'hex("{encoded}")' not in test:
        raise ValueError(f"{name} does not match the Kotlin fixtures")
    print(name, "OK")


f=mesh.FromRadio()
f.my_info.my_node_num=42
show('self',f)
f.channel.index=1
f.channel.role=2
f.channel.settings.name="Munte"
f.channel.settings.psk=b'NEVER_EXPORT'
f.channel.settings.uplink_enabled=True
show('channel',f)
f.node_info.num=0xddaaff01
f.node_info.user.long_name='Alex'
f.node_info.device_metrics.battery_level=78
f.node_info.device_metrics.voltage=4.09
f.node_info.hops_away=2
show('node',f)
f.config_complete_id=123
show('ready',f)
p=f.packet
setattr(p,'from',0xddaaff01)
p.to=0xffffffff
p.channel=1
p.decoded.portnum=1
p.decoded.payload='Bună!'.encode()
p.id=30
p.rx_snr=-6.75
p.rx_rssi=-108
show('text',f)
p.via_mqtt=True
show('mqtt',f)
p.via_mqtt=False
p.to=77
show('other',f)
p.to=42
show('direct',f)
t=tele.Telemetry()
t.device_metrics.battery_level=101
p.decoded.portnum=67
p.decoded.payload=t.SerializeToString()
show('tele',f)
p.decoded.portnum=5
p.decoded.request_id=1234
route=mesh.Routing()
route.error_reason=0
p.decoded.payload=route.SerializeToString()
show('ack',f)
out=mesh.ToRadio()
p=out.packet
p.to=0xddaaff01
p.channel=1
p.id=1234
p.hop_limit=3
p.want_ack=True
p.decoded.portnum=1
p.decoded.payload='Bună!'.encode()
show('out',out)

test = Path("android/app/src/test/java/io/github/nahida4479/ripplo/transport/lora/RadioFieldTest.kt").read_text(encoding="utf-8")
from meshtastic.protobuf import admin_pb2 as admin
config = admin.AdminMessage()
config.session_passkey = b"temporary"
entry = config.get_channel_response
entry.index = 1
entry.role = 2
entry.settings.psk = b"x"*16
entry.settings.name = "Cort"
entry.settings.uplink_enabled = True
entry.settings.downlink_enabled = True
entry.settings.module_settings.position_precision = 13
report = mesh.FromRadio()
report.channel.CopyFrom(entry)
show("report", report)
show("before", config)
command = mesh.ToRadio()
command.packet.to = 42
command.packet.want_ack = True
command.packet.id = 1234
command.packet.decoded.portnum = 6
command.packet.decoded.want_response = True
request = admin.AdminMessage()
request.get_channel_request = 2
command.packet.decoded.payload = request.SerializeToString()
show("read", command)
entry.settings.name = "Potecă"
entry.settings.uplink_enabled = False
show("after", config)
request.set_channel.CopyFrom(entry)
request.session_passkey = config.session_passkey
command.packet.decoded.want_response = False
command.packet.decoded.payload = request.SerializeToString()
show("write", command)

test = Path("android/app/src/test/java/io/github/nahida4479/ripplo/transport/lora/RadioHistoryTest.kt").read_text(encoding="utf-8")
position = mesh.Position()
position.latitude_i = 456789000
position.longitude_i = -123456000
position.time = 1750000000
position.precision_bits = 32
show('point',position)
out = mesh.ToRadio()
p = out.packet
p.to = 43
p.channel = 1
p.id = 1234
p.hop_limit = 3
p.want_ack = True
p.decoded.portnum = 3
p.decoded.payload = position.SerializeToString()
show('sendPoint',out)
frame = mesh.FromRadio()
frame.packet.CopyFrom(p)
setattr(frame.packet,'from',42)
show('receivePoint',frame)

test = Path("android/app/src/test/java/io/github/nahida4479/ripplo/transport/lora/RadioAtlasTest.kt").read_text(encoding="utf-8")
frame = mesh.FromRadio()
node = frame.node_info
node.num = 123
node.position.latitude_i = 456600000
node.position.longitude_i = 256100000
node.position.altitude = 634
node.position.time = 1750000000
node.device_metrics.battery_level = 76
node.device_metrics.uptime_seconds = 54321
show('atlasNode',frame)
air = tele.Telemetry()
air.environment_metrics.temperature = -2.5
air.environment_metrics.relative_humidity = 58.5
air.environment_metrics.barometric_pressure = 942.25
show('environment',air)

# Private MP1 payload inside a standard direct PRIVATE_APP envelope.
# Firmware does not need to understand the contents.
from hashlib import sha256
test = Path("android/app/src/test/java/io/github/nahida4479/ripplo/transport/lora/RadioPhotosTest.kt").read_text(encoding="utf-8")
nonce = bytes(range(8))
pixels = bytes([2, 2]) + bytes(range(48)) + b"\x01\x23"
header = b"MP1\x00" + len(pixels).to_bytes(2, "big") + nonce + sha256(nonce + pixels).digest()[:12]
out = mesh.ToRadio()
p = out.packet
p.to = 43
p.channel = 1
p.id = 1234
p.hop_limit = 3
p.decoded.portnum = 256
p.decoded.payload = header + pixels
show("sendPhoto", out)
frame = mesh.FromRadio()
frame.packet.CopyFrom(p)
setattr(frame.packet, "from", 42)
show("receivePhoto", frame)
