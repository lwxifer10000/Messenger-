package io.github.nahida4479.ripplo.bridge

import java.nio.ByteBuffer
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
        for(e in history)events[e["id"] as String]=e
    }
    private fun last(room:String,kind:String)=events.values.lastOrNull { it["room"]==room && it["kind"]==kind }
    private fun active(room:String)=last(room,"accept")!=null && last(room,"closed")==null && last(room,"decline")==null
    private fun base(m:Message,room:String,kind:String)=mapOf("room" to room,"kind" to kind,
        "id" to Hex.toHexString(m.id.bytes),"time" to m.timestamp)
    private fun time(e:Map<String,Any>)=(e["time"] as Number).toLong()

    private fun invitation(m:Message):Map<String,Any> {
        val b=BrambleBdf.decode(m.body)
        if(b.first()==0L) {
            require(b.size==6 || (b.size==7 && b[6]==Unit))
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
                "signature" to Hex.toHexString(signature))
        }
        val room=Hex.toHexString(b[1] as ByteArray)
        val invite=checkNotNull(last(room,"invite"))
        require(m.timestamp>time(invite))
        if(b.first()==3L && b.size==2)return base(m,room,"closed")
        require(b.size==3 || (b.size==4 && b[3]==Unit))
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

    private fun message(m:Message,room:String):Map<String,Any> {
        require(active(room))
        val invite=checkNotNull(last(room,"invite"))
        val b=BrambleBdf.decode(m.body)
        val a=b[1] as List<*>
        val member=author(a)
        val who=Hex.toHexString(member)
        val self=Hex.toHexString(mine)
        val creator=if(invite["creator"]==true) self else remote
        if(creator==self)require(who==remote || who==self)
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
        if(b[2]!=Unit)require(dependency(2)["kind"]=="post")
        require(dependency(3)["member"]==who)
        return base(m,room,"post")+fields+("text" to text)
    }

    private class Missing(val id:String):IllegalStateException()
    private val deferred=linkedMapOf<String,Pair<String,Message>>()

    // A post can arrive before its author's JOIN or its parent. Only a
    // signature-checked post may wait. No ACK until Flutter stores it.
    @Synchronized fun incoming(m:Message):List<Pair<Message,Map<String,Any>>> {
        val batch=mutableListOf<Pair<Message,Map<String,Any>>>()
        fun tryAdd(msg:Message) {
            val id=Hex.toHexString(msg.id.bytes)
            try {
                val e=receive(msg) ?: return
                deferred.remove(id)
                batch.add(msg to e)
            } catch(wait:Missing) {
                if(deferred.size<32 || id in deferred) deferred[id]=wait.id to msg
            }
        }
        tryAdd(m)
        var i=0
        while(i<batch.size) {
            val ready=batch[i++].second["id"]
            for((id,pair) in deferred.toMap()) {
                if(pair.first!=ready)continue
                deferred.remove(id)
                // Parsing and signatures passed before deferral. A dependency
                // with a different author, room or timestamp invalidates it.
                try { tryAdd(pair.second) } catch (_:IllegalArgumentException) {
                    rejectedDependency=true
                }
            }
        }
        return batch
    }
    var rejectedDependency=false
        private set

    @Synchronized fun receive(m:Message):Map<String,Any>? {
        val id=Hex.toHexString(m.id.bytes)
        val room=Hex.toHexString(m.groupId.bytes)
        if(m.groupId!=invites && last(room,"invite")==null)return null
        events[id]?.let { return it }
        require(events.size<256)
        val e=if(m.groupId==invites)invitation(m) else message(m,room)
        events[id]=e
        return e
    }

    @Synchronized fun create(room:String,kind:String,t:Long,text:String):Pair<Message,Map<String,Any>> {
        val factory=MessageFactoryImpl()
        if(kind=="invite") {
            val salt=Hex.decode(room)
            require(t>0 && salt.size==32 && text.isNotBlank() && text.encodeToByteArray().size<=100)
            val target=group(CLIENT,BrambleBdf.encode(local,text,salt))
            val id=Hex.toHexString(target.bytes)
            val sig=sign("$INVITATIONS/INVITE",BrambleBdf.encode(t,invites.bytes,target.bytes))
            val m=factory.createMessage(invites,t,BrambleBdf.encode(0,local,text,salt,Unit,sig))
            val e=base(m,id,kind)+mapOf("creator" to true,"name" to text,
                "pub" to Hex.toHexString(pub),"signature" to Hex.toHexString(sig))
            val previous=last(id,kind)
            require(if(previous==null) events.size<256 else previous==e)
            events[e["id"] as String]=e
            return m to e
        }
        val invite=checkNotNull(last(room,"invite"))
        require(t>time(invite) && last(room,"closed")==null)
        val group=GroupId(Hex.decode(room))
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
        val prior=events.values.lastOrNull { it["room"]==room && it["member"]==Hex.toHexString(mine) && time(it)<t }
        val body=if(kind=="join") {
            require(prior==null)
            val proof:Any=if(invite["creator"]==true) Unit else listOf(time(invite),Hex.decode(invite["signature"] as String))
            val sig=sign("$CLIENT/JOIN",BrambleBdf.encode(group.bytes,t,local,proof))
            BrambleBdf.encode(0,local,proof,sig)
        } else {
            require(kind=="post" && text.encodeToByteArray().size in 1..31744)
            val prev=Hex.decode(checkNotNull(prior)["id"] as String)
            val sig=sign("$CLIENT/POST",BrambleBdf.encode(group.bytes,t,local,Unit,prev,text))
            BrambleBdf.encode(1,local,Unit,prev,text,sig)
        }
        val m=factory.createMessage(group,t,body)
        return m to checkNotNull(receive(m))
    }
}
