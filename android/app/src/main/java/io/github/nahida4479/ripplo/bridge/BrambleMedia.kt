package io.github.nahida4479.ripplo.bridge

import org.briarproject.bramble.api.sync.Message
import org.briarproject.bramble.api.sync.MessageId

/** Briar private messaging 0.1–0.3. Never persist an orphaned part. */
internal class BrambleMedia {
    data class Part(val type: String, val data: ByteArray)
    data class Body(val text: String, val timer: Long, val parts: Map<MessageId,Part>, val extra: Map<String,Any> = emptyMap())
    private data class Header(val text: String, val timer: Long, val refs: Map<MessageId,String>)
    private val waiting = linkedMapOf<MessageId,Header>()
    private val files = linkedMapOf<MessageId,Part>()

    companion object {
        const val LIMIT = 32668
        fun timer(v: Long) = require(v in 60000L..31536000000L)
        fun descriptor(type: String): ByteArray {
            require(type.length in 3..80 && type.matches(Regex("[a-zA-Z0-9.+_-]+/[a-zA-Z0-9.+_-]+")))
            return BrambleBdf.encode(1,type)
        }
    }

    fun receive(m: Message): Map<MessageId,Body> {
        val raw = m.body
        val (list,offset) = BrambleBdf.prefix(raw)
        if (list.size==2 && list[0]==1L) {
            val type = list[1] as String
            descriptor(type)
            require(raw.size-offset in 1..LIMIT)
            require(files.size<64 || m.id in files)
            files[m.id]=Part(type,raw.copyOfRange(offset,raw.size))
        } else {
            require(offset==raw.size)
            if (list.size==1) return mapOf(m.id to Body(BrambleChat.text(raw),0,emptyMap()))
            require(list.size in 3..4 && list[0]==0L)
            val text = if(list[1]==Unit) "" else list[1] as String
            require(text.encodeToByteArray().size<=30720)
            val ttl = if(list.size==4 && list[3]!=Unit) (list[3] as Long).also(::timer) else 0L
            val refs=linkedMapOf<MessageId,String>()
            val headers=list[2] as List<*>
            require(headers.size<=10 && (headers.isNotEmpty() || text.isNotEmpty()))
            for (ref in headers) {
                require(ref is List<*> && ref.size==2)
                val bytes=ref[0] as ByteArray
                require(bytes.size==32)
                val type=ref[1] as String
                descriptor(type)
                require(refs.put(MessageId(bytes),type)==null)
            }
            if(refs.isEmpty())return mapOf(m.id to Body(text,ttl,emptyMap()))
            require(waiting.size<32 || m.id in waiting)
            waiting[m.id]=Header(text,ttl,refs)
        }
        val complete=linkedMapOf<MessageId,Body>()
        val it=waiting.iterator()
        while(it.hasNext()){
            val (id,h)=it.next()
            if(!h.refs.keys.all(files::containsKey)) continue
            it.remove()
            require(h.refs.all { (key,type) -> files.getValue(key).type==type })
            complete[id]=Body(h.text,h.timer,h.refs.keys.associateWith(files::getValue))
        }
        complete.values.forEach { body -> body.parts.keys.forEach(files::remove) }
        return complete
    }
}
