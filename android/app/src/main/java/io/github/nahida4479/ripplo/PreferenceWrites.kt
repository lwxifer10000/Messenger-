package io.github.nahida4479.ripplo

import android.content.SharedPreferences

/** For durable state transitions where the caller must check disk failure. */
// AndroidX edit(commit = true) returns Unit even when commit() fails.
// This helper must propagate false to backup and key-rotation callers.
@Suppress("UseKtx")
internal inline fun SharedPreferences.commitChanges(
    change: SharedPreferences.Editor.() -> Unit
): Boolean = edit().apply(change).commit()
