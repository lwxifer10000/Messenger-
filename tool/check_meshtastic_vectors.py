"""Cross-check JVM fixtures with meshtastic==2.7.11 in a separate Python environment.

No serial, BLE or network connection is opened. Run from the repository root.
"""
from pathlib import Path
from meshtastic.protobuf import mesh_pb2 as mesh, telemetry_pb2 as tele

test = Path("android/app/src/test/java/io/github/nahida4479/ripplo/transport/lora/RadioInteropTest.kt").read_text(encoding="utf-8")


def show(name, message):
    encoded = message.SerializeToString().hex()
    if f'hex("{encoded}")' not in test:
        raise ValueError(f"{name} does not match RadioInteropTest")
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
