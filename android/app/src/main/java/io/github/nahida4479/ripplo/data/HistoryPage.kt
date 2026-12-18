package io.github.nahida4479.ripplo.data

/** Page ciphertext before base64/JSON expansion. Allow one larger record
 * alone so older messages remain readable and the cursor always advances. */
internal class HistoryPage(after: String?) {
    companion object {
        const val LIMIT = 128
        const val BYTES = 1024 * 1024
        private val token = Regex("[A-Za-z0-9_-]{43}")
    }
    init { require(after == null || token.matches(after)) }
    var last: String? = after
        private set
    private var count = 0
    private var size = 0L

    fun add(key: String, bytes: Long): Boolean {
        require(token.matches(key) && key > last.orEmpty() && bytes in 0..Int.MAX_VALUE.toLong())
        if (count == LIMIT || count > 0 && bytes > BYTES - size) return false
        last = key
        size += bytes
        count++
        return true
    }
}
