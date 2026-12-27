package io.github.nahida4479.ripplo.bridge

import java.nio.ByteBuffer
import java.util.Base64
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.bouncycastle.util.encoders.Hex
import org.briarproject.bramble.api.Bytes
import org.briarproject.bramble.api.sync.GroupId
import org.briarproject.bramble.api.sync.Message
import org.briarproject.bramble.sync.MessageFactoryImpl

/** Briar private groups scoped to a paired contact.
 * Restore only records from the encrypted history for this contact. */
internal class BrambleGroups(private val key: Ed25519PrivateKeyParameters, private val remote: String) {
    companion object {
        const val CLIENT = "org.briarproject.briar.privategroup"
        const val INVITATIONS = "$CLIENT.invitation"
        const val SEALED = "org.meshchat.messenger.sealed"
        const val GROUP_FILES = "org.meshchat.messenger.groupfiles"
        // One 1 MiB file needs 35 signed records. Keep independent space
        // for regular posts waiting for their author or parent.
        private const val MAX_PENDING_PARTS = (1048576 + 30719) / 30720
        private const val MAX_PENDING_POSTS = 32
        const val FILES = "org.meshchat.messenger.chunks"
        fun group(client:String, descriptor:ByteArray) = GroupId(BrambleHandshake.calculate(null,
            "org.briarproject.bramble/GROUP_ID",byteArrayOf(1),client.encodeToByteArray(),ByteArray(4),descriptor))
        fun contact(client:String,a:ByteArray,b:ByteArray) = group(client,if(Bytes.compare(a,b)<0)
            BrambleBdf.encode(a,b) else BrambleBdf.encode(b,a))
        fun author(a:List<*>):ByteArray {
            require(a.size==3 && (a[0] as Number).toLong()==1L)
            val name=(a[1] as String).encodeToByteArray()
            val pub=a[2] as ByteArray
            require(name.size in 1..50 && pub.size==32)
            return BrambleHandshake.calculate(null,"org.briarproject.bramble/AUTHOR_ID",byteArrayOf(0,0,0,1),name,pub)
        }
        fun signed(label:String,data:ByteArray):ByteArray {
            val prefix=label.encodeToByteArray()
            return ByteBuffer.allocate(8+prefix.size+data.size).putInt(prefix.size).put(prefix)
                .putInt(data.size).put(data).array()
        }
        fun verify(pub:ByteArray,label:String,body:ByteArray,signature:ByteArray) {
            require(pub.size==32 && signature.size==64)
            val v=Ed25519Signer()
            v.init(false,Ed25519PublicKeyParameters(pub,0))
            val input=signed(label,body)
            v.update(input,0,input.size)
            require(v.verifySignature(signature))
        }
    }

    private val pub=key.generatePublicKey().encoded
    private val local=listOf(1,"Messenger-"+Hex.toHexString(pub).take(10),pub)
    val mine=author(local)
    val invites=contact(INVITATIONS,mine,Hex.decode(remote))
    val sealedGroup=contact(SEALED,mine,Hex.decode(remote))
    val files=contact(FILES,mine,Hex.decode(remote))
    private val events=linkedMapOf<String,Map<String,Any>>()
    private fun sign(label:String,body:ByteArray):ByteArray {
        val signer=Ed25519Signer()
        signer.init(true,key)
        val input=signed(label,body)
        signer.update(input,0,input.size)
        return signer.generateSignature()
    }
    @Synchronized fun restore(history:List<Map<String,Any>>) {
        require(history.size<=256)
        for(e in history)events[e["id"] as String]=if ("inviteTimer" in e) e - "note" else e
    }
    private fun last(room:String,kind:String)=events.values.lastOrNull { it["room"]==room && it["kind"]==kind }
    private fun active(room:String)=last(room,"accept")!=null && last(room,"closed")==null && last(room,"decline")==null
    private fun base(m:Message,room:String,kind:String)=mapOf("room" to room,"kind" to kind,
        "id" to Hex.toHexString(m.id.bytes),"time" to m.timestamp)
    private fun time(e:Map<String,Any>)=(e["time"] as Number).toLong()

    private fun invitation(m:Message):Map<String,Any> {
        val b=BrambleBdf.decode(m.body)
        if(b.first()==0L) {
            require(b.size in 6..7)
            val timer = if (b.size == 7 && b[6] != Unit)
                (b[6] as Long).also(BrambleMedia::timer) else null
            val creator=b[1] as List<*>
            require(Hex.toHexString(author(creator))==remote)
            val name=b[2] as String
            val salt=b[3] as ByteArray
            require(name.encodeToByteArray().size in 1..100 && salt.size==32)
            val group=group(CLIENT,BrambleBdf.encode(creator,name,salt))
            val room=Hex.toHexString(group.bytes)
            require(last(room,"invite")==null)
            require(b[4]==Unit || (b[4] as String).encodeToByteArray().size in 1..31744)
            val signature=b[5] as ByteArray
            verify(creator[2] as ByteArray,"$INVITATIONS/INVITE",
                BrambleBdf.encode(m.timestamp,invites.bytes,group.bytes),signature)
            return base(m,room,"invite")+mapOf("name" to name,"pub" to Hex.toHexString(creator[2] as ByteArray),
                "signature" to Hex.toHexString(signature))+
                (if(timer != null) mapOf("inviteTimer" to timer) else emptyMap())+
                (if(b[4] is String) mapOf("note" to b[4] as String) else emptyMap())
        }
        val room=Hex.toHexString(b[1] as ByteArray)
        val invite=checkNotNull(last(room,"invite"))
        // Briar's creator and invitee engines process ABORT independently
        // of JOIN/LEAVE ordering. The remote clock can trail the invite.
        if(b.first()==3L && b.size==2)return base(m,room,"closed")
        require(m.timestamp>time(invite))
        require(b.size in 3..4)
        // JOIN and LEAVE carry no invitation text. Retain the membership
        // decision independently of the visible invitation's lifetime.
        if (b.size == 4 && b[3] != Unit) BrambleMedia.timer(b[3] as Long)
        if(invite["creator"]==true) {
            require(last(room,"closed")==null && last(room,"decline")==null)
            val accepted=last(room,"accept")
            if(accepted==null) {
                require(b[2]==Unit && b.first() in listOf(1L,2L))
                return base(m,room,if(b.first()==1L)"accept" else "decline")
            }
            require(b.first()==2L && m.timestamp>time(accepted) &&
                Hex.toHexString(b[2] as ByteArray)==accepted["id"])
            return base(m,room,"closed")
        }
        val prior=last(room,"shared")?:invite
        require(Hex.toHexString(b[2] as ByteArray)==prior["id"] && m.timestamp>time(prior))
        if(b.first()==2L)return base(m,room,"closed")
        require(b.first()==1L && active(room) && prior==invite)
        return base(m,room,"shared")
    }

    private fun message(m:Message,room:String,forward:Boolean):Map<String,Any> {
        require(active(room))
        val invite=checkNotNull(last(room,"invite"))
        val b=BrambleBdf.decode(m.body)
        val a=b[1] as List<*>
        val member=author(a)
        val who=Hex.toHexString(member)
        val self=Hex.toHexString(mine)
        val creator=if(invite["creator"]==true) self else remote
        if(creator==self && !forward)require(who==remote || who==self)
        val fields=mapOf("member" to who,"name" to (a[1] as String))
        val group=m.groupId.bytes
        val public=a[2] as ByteArray
        if(b.first()==0L) {
            require(b.size==4)
            if(who==creator) require(b[2]==Unit)
            else {
                val proof=b[2] as List<*>
                require(proof.size==2 && (proof[0] as Long) in 1 until m.timestamp)
                val pair=contact(INVITATIONS,Hex.decode(creator),member)
                verify(Hex.decode(invite["pub"] as String),"$INVITATIONS/INVITE",
                    BrambleBdf.encode(proof[0] as Long,pair.bytes,group),proof[1] as ByteArray)
            }
            verify(public,"$CLIENT/JOIN",BrambleBdf.encode(group,m.timestamp,a,b[2]!!),b[3] as ByteArray)
            return base(m,room,"join")+fields
        }
        require(b.first()==1L && b.size==6)
        val text=b[4] as String
        require(text.encodeToByteArray().size in 1..31744)
        verify(public,"$CLIENT/POST",BrambleBdf.encode(group,m.timestamp,a,b[2]!!,b[3]!!,text),b[5] as ByteArray)
        fun dependency(i:Int):Map<String,Any> {
            val bytes=b[i] as ByteArray
            require(bytes.size==32)
            val id=Hex.toHexString(bytes)
            val prev=events[id] ?: throw Missing(id)
            require(prev["room"]==room && time(prev)<m.timestamp)
            return prev
        }
        require((b[3] as ByteArray).size==32)
        val parent=if(b[2]==Unit) null else dependency(2).also { require(it["kind"]=="post") }
        val previous = dependency(3)
        require(previous["member"] == who &&
            (previous["kind"] == "join" || previous["kind"] == "post"))
        val event=base(m,room,"post")+fields+mapOf("text" to text, "previous" to previous.getValue("id"))
        return if(parent==null) event else event+("parent" to parent.getValue("id"))
    }

    private class Missing(val id:String, val part:Boolean=false):IllegalStateException()
    private data class Pending(val dependency:String, val message:Message, val part:Boolean)
    private val deferred=linkedMapOf<String,Pending>()

    // A post can arrive before its author's JOIN or its parent. Only a
    // signature-checked post may wait. No ACK until Flutter stores it.
    @JvmOverloads @Synchronized fun incoming(m:Message,allowFiles:Boolean=true):List<Pair<Message,Map<String,Any>>> {
        if (!allowFiles) deferred.entries.removeAll { it.value.part }
        if(!allowFiles && m.groupId!=invites && last(Hex.toHexString(m.groupId.bytes),"invite")==null)
            return emptyList()
        val batch=mutableListOf<Pair<Message,Map<String,Any>>>()
        fun tryAdd(msg:Message) {
            val id=Hex.toHexString(msg.id.bytes)
            try {
                val e=receive(msg) ?: return
                deferred.remove(id)
                batch.add(msg to e)
            } catch(wait:Missing) {
                val limit = if (wait.part) MAX_PENDING_PARTS else MAX_PENDING_POSTS
                if (id in deferred || deferred.values.count { it.part == wait.part } < limit) {
                    deferred[id] = Pending(wait.id, msg, wait.part)
                } else {
                    rejectedDependency = true
                }
            }
        }
        tryAdd(m)
        var i=0
        while(i<batch.size) {
            val ready=batch[i++].second["id"]
            for((id,pair) in deferred.toMap()) {
                if(pair.dependency!=ready)continue
                deferred.remove(id)
                // Parsing and signatures passed before deferral. A dependency
                // with a different author, room or timestamp invalidates it.
                try { tryAdd(pair.message) } catch (_:IllegalArgumentException) {
                    rejectedDependency=true
                }
            }
        }
        return batch
    }
    var rejectedDependency=false
        private set

    private fun fileGroup(room:String) = group(GROUP_FILES,Hex.decode(room))
    private fun fileEvent(m:Message,forward:Boolean):Map<String,Any> {
        val b=BrambleBdf.decode(m.body)
        require(b.size==6 && (b[0] as ByteArray).size==32)
        val room=Hex.toHexString(b[0] as ByteArray)
        require(m.groupId==fileGroup(room) && active(room))
        val a=b[1] as List<*>
        val who=Hex.toHexString(author(a))
        if(last(room,"invite")?.get("creator")==true && !forward)
            require(who==remote || who==Hex.toHexString(mine))
        val ref=b[2] as ByteArray
        val filename=b[4] as String
        require(filename.encodeToByteArray().size in 1..384)
        val data=b[3] as ByteArray
        require(ref.size==32 && data.size in 55..30774)
        val buf=ByteBuffer.wrap(data)
        val total=buf.getInt(48)
        val index=buf.getShort(52).toInt()
        require(total in 1..1048576 && index in 0..((total-1)/30720) &&
            data.size==54+minOf(30720,total-index*30720))
        verify(a[2] as ByteArray,"$GROUP_FILES/PART",
            BrambleBdf.encode(m.groupId.bytes,m.timestamp,a,ref,data,filename),b[5] as ByteArray)
        val id=Hex.toHexString(ref)
        val join=events[id] ?: throw Missing(id, part=true)
        require(join["room"]==room && join["member"]==who && join["kind"]=="join" && time(join)<m.timestamp)
        return base(m,room,"piece")+mapOf("previous" to id, "member" to who,"name" to (a[1] as String),
            "filename" to filename, "frame" to Base64.getEncoder().encodeToString(data))
    }

    @Synchronized fun receive(m:Message):Map<String,Any>? = register(m,false)
    private fun register(m:Message,forward:Boolean):Map<String,Any>? {
        val id=Hex.toHexString(m.id.bytes)
        val room=Hex.toHexString(m.groupId.bytes)
        events[id]?.let { return it }
        require(events.size<256)
        val e=when {
            m.groupId==invites -> invitation(m)
            last(room,"invite")!=null -> message(m,room,forward)
            events.values.any { it["kind"]=="invite" && fileGroup(it["room"] as String)==m.groupId } -> fileEvent(m,forward)
            else -> return null
        }
        val record=if(m.groupId==invites) e else e+("wire" to Base64.getEncoder().encodeToString(m.body))
        events[id]=if ("inviteTimer" in record) record - "note" else record
        return record
    }

    // Only the creator can relay a signed record to another accepted invitee.
    // Reconstruct the original Bramble message, preserving its id and author.
    @Synchronized fun forward(room:String,kind:String,t:Long,wire:String,expected:String):Pair<Message,Map<String,Any>> {
        require(last(room,"invite")?.get("creator")==true && active(room) && last(room,"shared")!=null)
        require(kind in listOf("piece","join","post") && wire.length<=44000)
        val gid=if(kind=="piece") fileGroup(room) else GroupId(Hex.decode(room))
        val m=MessageFactoryImpl().createMessage(gid,t,Base64.getDecoder().decode(wire))
        require(Hex.toHexString(m.id.bytes)==expected)
        val e=checkNotNull(register(m,true))
        require(e["room"]==room && e["kind"]==kind)
        return m to e
    }

    @JvmOverloads @Synchronized fun create(room:String,kind:String,t:Long,text:String,parent:String?=null,filename:String="attachment.bin",note:String=""):Pair<Message,Map<String,Any>> {
        val factory=MessageFactoryImpl()
        require(parent==null || kind=="post")
        if(kind=="invite") {
            val salt=Hex.decode(room)
            require(t>0 && salt.size==32 && text.isNotBlank() && text.encodeToByteArray().size<=100)
            val target=group(CLIENT,BrambleBdf.encode(local,text,salt))
            val id=Hex.toHexString(target.bytes)
            val sig=sign("$INVITATIONS/INVITE",BrambleBdf.encode(t,invites.bytes,target.bytes))
            require(note.encodeToByteArray().size<=31744)
            val comment:Any=if(note.isEmpty()) Unit else note
            val m=factory.createMessage(invites,t,BrambleBdf.encode(0,local,text,salt,comment,sig))
            val e=base(m,id,kind)+mapOf("creator" to true,"name" to text,
                "pub" to Hex.toHexString(pub),"signature" to Hex.toHexString(sig))+
                (if(note.isNotEmpty()) mapOf("note" to note) else emptyMap())
            val previous=last(id,kind)
            require(if(previous==null) events.size<256 else previous==e)
            events[e["id"] as String]=e
            return m to e
        }
        val invite=checkNotNull(last(room,"invite"))
        require(t>time(invite))
        val group=GroupId(Hex.decode(room))
        if(kind=="closed") {
            // LEAVE references the last local invitation protocol message,
            // never a private-group post or the remote participant's JOIN.
            require(last(room,"shared")!=null && last(room,"decline")==null)
            val previous=checkNotNull(last(room,if(invite["creator"]==true) "shared" else "accept"))
            require(t>time(previous))
            val m=factory.createMessage(invites,t,BrambleBdf.encode(2,group.bytes,Hex.decode(previous["id"] as String)))
            val e=base(m,room,kind)
            require(last(room,kind)?.let { it==e } ?: (events.size<256))
            events[e["id"] as String]=e
            return m to e
        }
        require(last(room,"closed")==null)
        if(kind=="shared") {
            require(invite["creator"]==true && active(room) && t>time(checkNotNull(last(room,"accept"))))
            val m=factory.createMessage(invites,t,BrambleBdf.encode(1,group.bytes,Hex.decode(invite["id"] as String)))
            val e=base(m,room,kind)
            require(last(room,kind)?.let { it==e } ?: (events.size<256))
            events[e["id"] as String]=e
            return m to e
        }
        if(kind=="accept" || kind=="decline") {
            require(invite["creator"]!=true)
            val m=factory.createMessage(invites,t,BrambleBdf.encode(if(kind=="accept")1 else 2,group.bytes,Unit))
            val e=base(m,room,kind)
            require(last(room,"decline")==null || events[e["id"]]==e)
            require(last(room,"accept")==null || events[e["id"]]==e)
            events[e["id"] as String]=e
            return m to e
        }
        require(active(room) && last(room,"shared")!=null)
        if(kind=="piece") {
            val join=events.values.last { it["room"]==room && it["kind"]=="join" && it["member"]==Hex.toHexString(mine) && time(it)<t }
            val ref=Hex.decode(join["id"] as String)
            val data=Base64.getDecoder().decode(text)
            val gid=fileGroup(room)
            val sig=sign("$GROUP_FILES/PART",BrambleBdf.encode(gid.bytes,t,local,ref,data,filename))
            val m=factory.createMessage(gid,t,BrambleBdf.encode(group.bytes,local,ref,data,filename,sig))
            return m to checkNotNull(receive(m))
        }
        // History order can change on restore or when a dependency arrives late.
        val self = Hex.toHexString(mine)
        val prior = events.values.asSequence().filter {
            it["room"] == room && (it["kind"] == "join" || it["kind"] == "post") &&
                it["member"] == self && time(it) < t
        }.maxByOrNull(::time)
        val body=if(kind=="join") {
            require(prior==null)
            val proof:Any=if(invite["creator"]==true) Unit else listOf(time(invite),Hex.decode(invite["signature"] as String))
            val sig=sign("$CLIENT/JOIN",BrambleBdf.encode(group.bytes,t,local,proof))
            BrambleBdf.encode(0,local,proof,sig)
        } else {
            require(kind=="post" && text.encodeToByteArray().size in 1..31744)
            val prev=Hex.decode(checkNotNull(prior)["id"] as String)
            val ref:Any=if(parent==null) Unit else {
                val post=checkNotNull(events[parent])
                require(post["room"]==room && post["kind"]=="post" && time(post)<t)
                Hex.decode(parent)
            }
            val sig=sign("$CLIENT/POST",BrambleBdf.encode(group.bytes,t,local,ref,prev,text))
            BrambleBdf.encode(1,local,ref,prev,text,sig)
        }
        val m=factory.createMessage(group,t,body)
        return m to checkNotNull(receive(m))
    }
}
