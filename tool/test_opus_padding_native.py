"""Verify standard Opus padding with the native decoder, independent of Flutter."""
import ctypes as C
import ctypes.util
import math
import unittest


class NativeOpusPadding(unittest.TestCase):
    def test_padding_preserves_decoded_pcm(self):
        path = ctypes.util.find_library("opus")
        if not path:
            self.skipTest("libopus not installed")
        lib = C.CDLL(path)
        packet = C.POINTER(C.c_ubyte)
        pcm = C.POINTER(C.c_int16)
        lib.opus_encoder_create.argtypes = [C.c_int, C.c_int, C.c_int, C.POINTER(C.c_int)]
        lib.opus_encoder_create.restype = C.c_void_p
        lib.opus_decoder_create.argtypes = [C.c_int, C.c_int, C.POINTER(C.c_int)]
        lib.opus_decoder_create.restype = C.c_void_p
        lib.opus_encode.argtypes = [C.c_void_p, pcm, C.c_int, packet, C.c_int]
        lib.opus_decode.argtypes = [C.c_void_p, packet, C.c_int, pcm, C.c_int, C.c_int]
        lib.opus_packet_pad.argtypes = [packet, C.c_int, C.c_int]
        lib.opus_encoder_destroy.argtypes = [C.c_void_p]
        lib.opus_decoder_destroy.argtypes = [C.c_void_p]
        error = C.c_int()
        enc = lib.opus_encoder_create(48000, 1, 2049, C.byref(error))
        self.assertTrue(enc and not error.value)
        self.addCleanup(lib.opus_encoder_destroy, enc)
        a = lib.opus_decoder_create(48000, 1, C.byref(error))
        self.assertTrue(a and not error.value)
        self.addCleanup(lib.opus_decoder_destroy, a)
        b = lib.opus_decoder_create(48000, 1, C.byref(error))
        self.assertTrue(b and not error.value)
        self.addCleanup(lib.opus_decoder_destroy, b)
        for frame in range(120):
            samples = (C.c_int16 * 960)(*[
                int(5000 * math.sin(2 * math.pi * (220 + frame % 40) *
                    (frame * 960 + i) / 48000)) for i in range(960)
            ])
            plain = (C.c_ubyte * 1275)()
            n = lib.opus_encode(enc, samples, 960, plain, 1275)
            self.assertGreater(n, 0)
            padded = (C.c_ubyte * 1275)()
            C.memmove(padded, plain, n)
            size = min(1275, ((n + 15) // 16) * 16)
            self.assertLessEqual(size - n, 15)
            self.assertEqual(lib.opus_packet_pad(padded, n, size), 0)
            u, v = (C.c_int16 * 960)(), (C.c_int16 * 960)()
            self.assertEqual(lib.opus_decode(a, plain, n, u, 960, 0), 960)
            self.assertEqual(lib.opus_decode(b, padded, size, v, 960, 0), 960)
            self.assertEqual(bytes(u), bytes(v))


if __name__ == "__main__":
    unittest.main()
