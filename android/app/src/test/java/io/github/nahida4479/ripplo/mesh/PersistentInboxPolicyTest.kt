package io.github.nahida4479.ripplo.mesh

import org.junit.Assert.*
import org.junit.Test

class PersistentInboxPolicyTest {
    @Test fun bootRequiresSavedIdentityAndLocalOptIn() {
        for (tag in listOf(null,""," ","sealed")) {
            for (enabled in listOf(true,false)) for (paused in listOf(true,false)) {
                assertEquals(enabled && !paused && tag == "sealed",
                    PersistentInboxPolicy.resume(enabled,paused,tag))
            }
        }
    }

    @Test fun noEngineRetentionAfterOptOutOrWithoutServiceAndSession() {
        for (mask in 0..15) {
            assertEquals(mask == 15, PersistentInboxPolicy.retain(
                mask and 1 != 0, mask and 2 != 0, mask and 4 != 0, mask and 8 != 0))
        }
    }
}
