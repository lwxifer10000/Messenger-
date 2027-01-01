package main

import(
	"bytes"
	"context"
	"encoding/json"
	"encoding/pem"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"
	"golang.org/x/sys/unix"
)

func TestGatewaySessionWithBorrowedNativeDescriptor(t *testing.T){
	// Public-form test address belongs to a virtual server ONLY. The CI
	// namespace has no Internet interface or route, and no host dialer.
	ip:=netip.MustParseAddr("9.9.9.9")
	b,e:=newNode(ip);if e!=nil{t.Fatal(e)};defer b.close()
	fds,e:=unix.Socketpair(unix.AF_UNIX,unix.SOCK_DGRAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC,0);if e!=nil{t.Fatal(e)}
	defer unix.Close(fds[0]);defer unix.Close(fds[1])
	w,e:=attachPrivateFD(b,fds[1]);if e!=nil{t.Fatal(e)};defer w.close()
	cert,_:=testResolverCert(t)
	ln,e:=b.listen(853);if e!=nil{t.Fatal(e)};defer ln.Close()
	var queries atomic.Uint64
	go func(){for{c,e:=ln.Accept();if e!=nil{return};go fixtureDNSFor(c,cert,&queries,ip)}}()
	relay,e:=b.listen(5233);if e!=nil{t.Fatal(e)};defer relay.Close()
	payload:=[]byte("real loopback listener, native descriptor, protected relay path")
	go func(){c,e:=relay.Accept();if e!=nil{return};defer c.Close();_ = c.SetDeadline(time.Now().Add(8*time.Second))
		p:=make([]byte,len(payload));if _,e=io.ReadFull(c,p);e==nil{_ = writeAll(c,p)}}()
	def:=gatewayDefinition{ResolverAddress:"9.9.9.9:853",ResolverName:"resolver.test",
		ResolverCA:string(pem.EncodeToMemory(&pem.Block{Type:"CERTIFICATE",Bytes:cert.Certificate[0]})),
		Relays:[]relayDefinition{{Host:"relay.test",Port:5233,Addresses:[]string{"9.9.9.9"}},
			{Host:"other.test",Port:5233,Addresses:[]string{"8.8.8.8"}}}}
	data,e:=json.Marshal(def);if e!=nil{t.Fatal(e)}
	for _,invalid:=range [][]byte{nil,append(append([]byte{},data...),[]byte("{}")...),[]byte(`{"bogus":true}`)}{
		if _,e=parseGatewayConfig(invalid);e==nil{t.Fatal("invalid configuration accepted")}
	}
	bad:=def;bad.Relays=[]relayDefinition{{Host:"relay.test",Port:5233,Addresses:[]string{"127.0.0.1"}}}
	invalid,_:=json.Marshal(bad);if _,e=parseGatewayConfig(invalid);e==nil{t.Fatal("private relay accepted")}
	ctx,cancel:=context.WithTimeout(context.Background(),20*time.Second);defer cancel()
	if g,e:=openGatewaySession(ctx,-1,data);e==nil{g.close();t.Fatal("invalid FD accepted")}
	g,e:=openGatewaySession(ctx,fds[0],data);if e!=nil{t.Fatal(e)};defer g.close()
	// Go duplicates the packet FD; the original is still valid and owned
	// by the native caller (no port/descriptor borrowed forever).
	if _,e=unix.FcntlInt(uintptr(fds[0]),unix.F_GETFD,0);e!=nil{t.Fatal("borrowed fd closed")}
	addr:=g.proxy.listener.Addr().String()
	if g.proxy.address()!=g.proxy.creds.user+":"+g.proxy.creds.password+"@"+addr{t.Fatal("SDK auth encoding")}
	open:=func()net.Conn{
		c,e:=net.DialTimeout("tcp4",addr,2*time.Second);if e!=nil{t.Fatal(e)}
		_ = c.SetDeadline(time.Now().Add(6*time.Second));return c
	}
	c:=open();sockAuth(t,c,g.proxy.creds,true)
	// Resolver returns 9.9.9.9 for other.test, but it is pinned to 8.8.8.8.
	// A permitted IP for a different relay must not authorize this one.
	sockRequest(t,c,"other.test",5233,4);c.Close()
	c=open();sockAuth(t,c,g.proxy.creds,true);sockRequest(t,c,"relay.test",5233,0)
	if e=writeAll(c,payload);e!=nil{t.Fatal(e)}
	got,e:=exact(c,len(payload));if e!=nil||!bytes.Equal(got,payload){t.Fatal("protected gateway payload",e)}
	_ = c.Close()
	if queries.Load()!=2||w.tx[0].Load()==0||w.rx[0].Load()==0{t.Fatal("missing route evidence")}
	g.close();g.close()
	if _,e=unix.FcntlInt(uintptr(fds[0]),unix.F_GETFD,0);e!=nil{t.Fatal("gateway closed caller's fd")}
	if c,e=net.DialTimeout("tcp4",addr,time.Second);e==nil{c.Close();t.Fatal("closed listener accepted connection")}
	t.Log("verified immutable per-relay IP policy, authenticated listener, native FD ownership and ordered shutdown")
}
