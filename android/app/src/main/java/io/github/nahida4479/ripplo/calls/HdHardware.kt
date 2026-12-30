package io.github.nahida4479.ripplo.calls

import android.media.MediaCodecList

/** Query video capabilities lazily, only when sending or receiving video. */
internal object HdHardware {
    fun supported(encoder: Boolean): Int = runCatching {
        var mask = 0
        for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
            if (info.isEncoder != encoder || !info.isHardwareAccelerated || info.isAlias) continue
            for (type in info.supportedTypes) {
                val bit = when {
                    type.equals("video/x-vnd.on2.vp8", true) -> HdDefinition.VP8
                    type.equals("video/avc", true) -> HdDefinition.AVC
                    else -> continue
                }
                if (runCatching {
                    info.getCapabilitiesForType(type).videoCapabilities?.areSizeAndRateSupported(
                        HdDefinition.WIDTH, HdDefinition.HEIGHT, HdProfile.FPS.toDouble()) == true
                }.getOrDefault(false)) mask = mask or bit
            }
        }
        mask
    }.getOrDefault(0)
}
