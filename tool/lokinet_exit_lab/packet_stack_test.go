package main

import (
	"bytes"
	"context"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"
	"golang.org/x/sys/unix"
)

func TestVirtualTCP(t *testing.T) {
	a,e:=newNode(clientIP);if e!=nil{t.Fatal(e)};defer a.close()
	b,e:=newNode(relayIP);if e!=nil{t.Fatal(e)};defer b.close()
	w,e:=newWire(a,b);if e!=nil{t.Fatal(e)};defer w.close()
	l,e:=b.listen(5233);if e!=nil{t.Fatal(e)};defer l.Close()
	payload:=bytes.Repeat([]byte("XFTP-packet-test!"),32768)
	done:=make(chan error,1)
	go func(){
		c,e:=l.Accept();if e!=nil{done<-e;return};defer c.Close()
		_ = c.SetDeadline(time.Now().Add(15*time.Second))
		data:=make([]byte,len(payload))
		_,e=io.ReadFull(c,data);if e==nil{e=writeAll(c,data)};done<-e
	}()
	ctx,cancel:=context.WithTimeout(context.Background(),10*time.Second);defer cancel()
	c,e:=a.dial(ctx,netip.AddrPortFrom(relayIP,5233));if e!=nil{t.Fatal(e)};defer c.Close()
	_ = c.SetDeadline(time.Now().Add(15*time.Second))
	if e=writeAll(c,payload);e!=nil{t.Fatal(e)}
	out:=make([]byte,len(payload));if _,e=io.ReadFull(c,out);e!=nil{t.Fatal(e)}
	if !bytes.Equal(out,payload){t.Fatal("data mismatch")}
	if e=<-done;e!=nil{t.Fatal(e)}
	if w.tx[0].Load()==0||w.tx[1].Load()==0||w.rx[0].Load()==0||w.rx[1].Load()==0{t.Fatal("no packet evidence")}
	t.Logf("%d bytes each way through actual userspace TCP over AF_UNIX",len(payload))
	// No forwarding path to an unrelated address, no system socket fallback.
	ctx2,cancel2:=context.WithTimeout(context.Background(),200*time.Millisecond);defer cancel2()
	unreachable,e:=a.dial(ctx2,netip.MustParseAddrPort("192.0.2.99:5223"))
	if e==nil{unreachable.Close();t.Fatal("unexpected route")}
}
func TestSocksRejectsPublic(t *testing.T){
	c,s:=net.Pipe();defer c.Close();defer s.Close()
	go func(){socksHandshake(s);s.Close()}()
	_ = c.SetDeadline(time.Now().Add(time.Second))
	if e:=writeAll(c,[]byte{5,1,0});e!=nil{t.Fatal(e)}
	res,e:=exact(c,2);if e!=nil||!bytes.Equal(res,[]byte{5,0}){t.Fatal(res,e)}
	if e=writeAll(c,[]byte{5,1,0,1,203,0,113,1,0x14,0x67});e!=nil{t.Fatal(e)}
	res,e=exact(c,10);if e!=nil||res[1]!=2{t.Fatal("public destination not denied",res,e)}
}

func TestSdkLoopbackAuthCompatibility(t *testing.T){
	// The existing fixture supports isolation credentials with empty
	// password; this is solely an offline SDK test, not production auth.
	c,s:=net.Pipe();defer c.Close();defer s.Close()
	type result struct{r rule;e error};done:=make(chan result,1)
	go func(){r,e:=socksHandshake(s);done<-result{r,e};s.Close()}()
	_ = c.SetDeadline(time.Now().Add(time.Second))
	if e:=writeAll(c,[]byte{5,2,0,2});e!=nil{t.Fatal(e)}
	res,e:=exact(c,2);if e!=nil||!bytes.Equal(res,[]byte{5,2}){t.Fatal(res,e)}
	if e=writeAll(c,[]byte{1,1,'x',0});e!=nil{t.Fatal(e)}
	res,e=exact(c,2);if e!=nil||!bytes.Equal(res,[]byte{1,0}){t.Fatal(res,e)}
	if e=writeAll(c,[]byte{5,1,0,1,127,0,0,1,0x14,0x67});e!=nil{t.Fatal(e)}
	got:=<-done
	if got.e!=nil||got.r.port!=5223||got.r.host!="127.0.0.1"{t.Fatal(got)}
}

func TestVirtualPacketBackpressureBounded(t *testing.T){
	fds,e:=unix.Socketpair(unix.AF_UNIX,unix.SOCK_DGRAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC,0);if e!=nil{t.Fatal(e)}
	defer unix.Close(fds[0]);defer unix.Close(fds[1])
	_ = unix.SetsockoptInt(fds[0],unix.SOL_SOCKET,unix.SO_SNDBUF,4096)
	data:=make([]byte,1400)
	full:=false
	for i:=0;i<10000;i++{
		_,e:=unix.SendmsgN(fds[0],data,nil,nil,unix.MSG_DONTWAIT)
		if e==unix.EAGAIN{full=true;break}
		if e!=nil{t.Fatal(e)}
	}
	if !full{t.Fatal("did not saturate private queue")}
	ctx,cancel:=context.WithCancel(context.Background());cancel()
	if sendVirtualPacket(ctx,fds[0],data){t.Fatal("cancelled send succeeded")}
	start:=time.Now()
	if sendVirtualPacket(context.Background(),fds[0],data){t.Fatal("full queue send succeeded")}
	if time.Since(start)>250*time.Millisecond{t.Fatal("private worker blocked")}
	drained:=make(chan struct{})
	go func(){defer close(drained);time.Sleep(time.Millisecond);buf:=make([]byte,1400);for{_,e:=unix.Read(fds[1],buf);if e!=nil{return}}}()
	ok:=sendVirtualPacket(context.Background(),fds[0],data)
	<-drained
	if !ok{t.Fatal("did not recover from short backpressure")}
}
