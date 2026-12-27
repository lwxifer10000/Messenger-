/// Stateless priority shared by text and chunked attachments. The caller
/// takes a new snapshot on retry and validates the live peer before sending.
const wifiMedia = {'wifi-direct', 'wifi-aware', 'lan', 'wifi', 'aware'};
const bluetoothMedia = {'ble', 'l2cap', 'bluetooth'};

Iterable<String> messagePaths({
  bool relay = false,
  required bool wifiPeer,
  required bool mobilePeer,
  required bool localWifi,
  required bool bluetooth,
  required bool radio,
  required bool radioOnly,
}) sync* {
  if (!radioOnly) {
    if (wifiPeer) yield 'p2pWifi';
    if (localWifi) yield 'localWifi';
    if (mobilePeer) yield 'p2pMobile';
    if (relay) yield 'mqttRelay';
    if (bluetooth) yield 'bluetooth';
  }
  if (radio) yield 'meshtastic';
}

({String via, String medium})? attachmentPath({
  required bool wifiPeer,
  required bool mobilePeer,
  required bool relay,
  required bool directOnly,
  required bool radioOnly,
  required bool restricted,
  required String? node,
  required String? medium,
}) {
  if (radioOnly || restricted) return null;
  final local = node != null && medium != null;
  final route = messagePaths(
    wifiPeer: wifiPeer,
    mobilePeer: mobilePeer,
    relay: relay,
    localWifi: local && wifiMedia.contains(medium),
    bluetooth: local && bluetoothMedia.contains(medium),
    radio: false,
    radioOnly: radioOnly,
  ).firstOrNull;
  if (route != null && route != 'localWifi' && route != 'bluetooth') {
    return (via: route, medium: route);
  }
  if (node != null && medium != null) return (via: node, medium: medium);
  return directOnly ? null : (via: 'local', medium: 'mesh');
}
