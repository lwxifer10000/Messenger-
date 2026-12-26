package io.github.nahida4479.ripplo.bridge

import java.io.File
import java.net.Socket
import java.security.SecureRandom
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.bouncycastle.crypto.params.Ed25519PrivateKeyParameters
import net.freehaven.tor.control.TorControlConnection

/** Two synthetic Messenger endpoints. Only accepts the isolated loopback test network. */
private class LabTor(dir: File, number: Int): BrambleTor, AutoCloseable {
    private val socket = Socket("127.0.0.1",39400+number)
    private val control = TorControlConnection(socket)
    private val expected = 39300+number
    init {
        try {
            control.launchThread(true)
            control.authenticate(File(dir,"$number/control_auth_cookie").readBytes())
            check(control.getConf("TestingTorNetwork").single().value()=="1")
            check(briarSocks()==expected)
        } catch (e: Exception) {
            socket.close()
            throw e
        }
    }
    override fun briarSocks() = TorRemote.handle(control, TorRemote.POLL, 0, "", null)
        .toInt().also { check(it == expected) }
    override fun publishBriar(port: Int): String =
        TorRemote.handle(control, TorRemote.ADD, port, expected.toString(), null)
    override fun publishPending(port: Int, blob: ByteArray): String =
        TorRemote.handle(control, TorRemote.ADD, port, expected.toString(), blob)
    override fun removeBriar(host: String) {
        TorRemote.handle(control, TorRemote.DELETE, 0, host, null)
    }
    override fun close()=socket.close()
}

fun main(args:Array<String>){
    val dir=File(args.single())
    val pool=Executors.newFixedThreadPool(2)
    val storage=arrayOfNulls<ByteArray>(2)
    val keys=List(2){Ed25519PrivateKeyParameters(SecureRandom())}
    val authors=Array(2){""}
    try {
        LabTor(dir,8).use { left -> LabTor(dir,9).use { right ->
            BrambleOnion(left).use { check(BrambleOnion.valid(it.host)) }
            println("PASS service-side Tor control with ephemeral Briar onion")
            // Exercise the standalone check without a chat, a persistent
            // identity, or an artificial delay for descriptor propagation.
            val listener = BramblePending()
            val initiator = BramblePending()
            val listening = pool.submit {
                listener.begin(initiator.link).use { it.listen(left) }
            }
            initiator.begin(listener.link).use { attempt ->
                val port = right.briarSocks()
                BrambleOnion.awaitService(port, attempt.host, null) {
                    right.briarSocks() == port
                }.use { socket ->
                    socket.soTimeout = 15000
                    attempt.verify(socket, System.currentTimeMillis())
                }
            }
            listening.get(25, TimeUnit.SECONDS)
            println("PASS standalone Bramble check over Tor before contact exchange")
            val controllers=listOf(left,right)
            repeat(2){ round ->
                val live=List(2){ i ->
                    val resume=BrambleResume("lab$i",authors[i],{storage[i]},{storage[i]=it})
                    BrambleLive("lab$i",keys[i],resume)
                }
                val links=List(2){BramblePending()}
                val jobs=live.mapIndexed { i,c -> pool.submit {
                    if(round==0)links[i].begin(links[1-i].link).use { attempt ->
                        if(i==0)attempt.listen(left,c)
                        else {
                            BrambleOnion.awaitService(right.briarSocks(),attempt.host,c){ true }.use { s ->
                                c.attach(s)
                                attempt.verify(s,System.currentTimeMillis(),false,c)
                            }
                        }
                    } else {
                        val r=checkNotNull(c.resume)
                        r.connect(controllers[i],c)
                    }
                } }
                fun until(condition:()->Boolean){
                    repeat(1600){
                        jobs.filter{it.isDone}.forEach{it.get()}
                        live.forEach { it.poll("") }
                        if(condition())return
                        Thread.sleep(100)
                    }
                    error("Timed out in round $round")
                }
                try {
                    until { live.all { it.poll("")["ready"]==true } }
                    if (round == 1) {
                        // Longer than the 60s official and 90s Messenger read deadlines.
                        repeat(96) {
                            Thread.sleep(1000)
                            live.forEach {
                                val state = it.poll("")
                                check(state["ready"] == true && state["mid"] == "")
                            }
                        }
                        println("PASS 96s idle without chat records on resumed Tor streams")
                    }
                    live.forEachIndexed { i,c ->
                        val author=c.poll("")["author"] as String
                        check(author.isNotEmpty() && (round==0 || authors[i]==author))
                        authors[i]=author
                        val body="lab-$round-$i"
                        val mid=c.submit(body)
                        val other=live[1-i]
                        until { other.poll("")["mid"]==mid }
                        check(other.poll("")["text"]==body)
                        other.poll(mid)
                        until { mid in (c.poll("")["acks"] as List<*>) }
                    }
                    if(round==1){
                        val a=live[0]
                        val b=live[1]
                        until { live.all { it.poll("")["groupFiles"]==true && it.poll("")["minor"]==3 } }
                        val stamp=System.currentTimeMillis()
                        val photo=ByteArray(32668){it.toByte()}
                        val rich=a.submitRich("lab",stamp,60000,"image/jpeg",photo)
                        until { b.poll("")["mid"]==rich }
                        val part=(b.poll("")["parts"] as List<*>).single() as Map<*,*>
                        check(photo.contentEquals(part["data"] as ByteArray))
                        b.poll(rich)
                        until { rich in (a.poll("")["acks"] as List<*>) }
                        var room="ab".repeat(32)
                        var t=stamp
                        fun exchange(from:BrambleLive,to:BrambleLive,kind:String,text:String="",note:String=""):Map<*,*> {
                            val sent=from.active().sendGroup(room,kind,++t,text,note=note)
                            until { to.poll("")["mid"]==sent["id"] }
                            val event=to.poll("")["event"] as Map<*,*>
                            check(event["kind"]==kind && event["room"]==sent["room"])
                            to.poll(sent["id"] as String)
                            until { sent["id"] in (from.poll("")["acks"] as List<*>) }
                            return event
                        }
                        val invite=exchange(a,b,"invite","Lab","Welcome")
                        check(invite["note"]=="Welcome")
                        room=invite["room"] as String
                        exchange(b,a,"accept")
                        exchange(a,b,"shared")
                        exchange(a,b,"join")
                        exchange(b,a,"join")
                        val first=exchange(a,b,"post","First")
                        val reply=b.active().sendGroup(room,"post",++t,"Reply",first["id"] as String)
                        until { a.poll("")["mid"]==reply["id"] }
                        check((a.poll("")["event"] as Map<*,*>)["parent"]==first["id"])
                        a.poll(reply["id"] as String)
                        exchange(b,a,"closed")
                        println("PASS timed attachment, invitation note, JOIN, POST, reply and LEAVE over Tor")
                    }
                    println("PASS Tor Onion Bramble round $round, duplex with ACK")
                } finally {
                    live.forEach{it.close()}
                    jobs.forEach{runCatching { it.get(4,TimeUnit.SECONDS) }}
                }
            }
        } }
    } finally {pool.shutdownNow()}
}
