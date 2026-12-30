from io import BytesIO
import unittest
from zipfile import ZipFile

from check_call_endpoints import check


class CallEndpointTests(unittest.TestCase):
    def apk(self, payload):
        data = BytesIO()
        with ZipFile(data, 'w') as archive:
            archive.writestr('classes.dex', b'')
            archive.writestr('lib/arm64-v8a/libapp.so', b'')
            archive.writestr('lib/arm64-v8a/libmedia.so', payload)
        return data

    def test_native_discovery_addresses(self):
        for endpoint in (b'STUN:host.test:3478', b'turns:[2001:db8::1]:5349',
                         b'stun.cloudflare.com', b'TURN://relay.test:80'):
            with self.subTest(endpoint=endpoint), self.assertRaises(ValueError):
                check(self.apk(endpoint))

    def test_protocol_names_are_not_endpoints(self):
        check(self.apk(b'STUN TURN TLS ICE turn:%s'))
