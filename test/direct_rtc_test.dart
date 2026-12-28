import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/simplex/rtc.dart';

void main() {
  test(
    'Direct options carry no server secrets',
    () async {
      const policy = RtcOptions.direct();
      expect(await policy.resolve(), {'direct': true});
      expect(policy.toStored, throwsStateError);
      expect(policy.relayOnly, isFalse);
      expect(policy.wifiHandover, isFalse);
    },
  );
  test('LAN, direct and legacy relay candidates cannot be interchanged', () {
    String offer(String ip, String type) =>
        'v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=fingerprint:sha-256 01:02\r\na=candidate:1 1 UDP 1 $ip 10001 typ $type\r\n';
    for (final address in ['1.1.1.1', '2606:4700:4700::1111']) {
      for (final type in ['srflx', 'relay']) {
        final sdp = offer(address, type);
        bool call(String value) => validRtcSdp(value, direct: true, adaptive: true);
        expect(call(sdp), type == 'srflx');
        expect(call(offer('100.64.0.2', type)), isFalse);
        expect(call(offer(address, '$type rport 1234')), isFalse);
        expect(call(offer(address, '$type RADDR 10.1.2.3')), isFalse);
        expect(validRtcSdp(sdp, direct: true), isFalse);
      }
      expect(validRtcSdp(offer(address, 'host'), direct: true), isTrue);
      expect(validRtcSdp(offer(address, 'host')), isFalse);
      expect(validRtcSdp(offer(address, 'relay'), direct: true), isFalse);
    }
    for (final address in [
      '127.0.0.1',
      '10.0.0.2',
      '100.64.1.2',
      '192.168.1.3',
      '::1',
      'fe80::a',
      'fc00::1',
      'foo.local',
    ]) {
      expect(validRtcSdp(offer(address, 'host'), direct: true), isFalse);
    }
  });
}
