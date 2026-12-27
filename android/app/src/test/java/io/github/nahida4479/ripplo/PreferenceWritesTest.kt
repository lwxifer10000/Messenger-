package io.github.nahida4479.ripplo

import android.content.SharedPreferences
import java.lang.reflect.Proxy
import org.junit.Assert.assertEquals
import org.junit.Test

class PreferenceWritesTest {
    @Test fun synchronousWritesReportDiskFailureAndNeverApplyTwice() {
        for (success in listOf(false, true)) {
            val calls = mutableListOf<String>()
            val type = SharedPreferences.Editor::class.java
            val editor = Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { self, method, _ ->
                calls.add(method.name)
                when (method.name) {
                    "putString" -> self
                    "commit" -> success
                    else -> error(method.name)
                }
            }
            val prefs = SharedPreferences::class.java
            val store = Proxy.newProxyInstance(prefs.classLoader, arrayOf(prefs)) { _, method, _ ->
                check(method.name == "edit")
                editor
            } as SharedPreferences
            assertEquals(success, store.commitChanges { putString("tag", "test") })
            assertEquals(listOf("putString", "commit"), calls)
        }
    }
}
