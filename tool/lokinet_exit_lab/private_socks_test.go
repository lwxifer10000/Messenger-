package main

import(
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"
)

func sockAuth(t *testing.T,c net.Conn,creds proxyCredentials,ok bool){
	t.Helper()
	if e:=writeAll(c,[]byte{5,2,0,2});e!=nil{t.Fatal(e)}
	r,e:=exact(c,2);if e!=nil||!bytes.Equal(r,[]byte{5,2}){t.Fatal("auth method",r,e)}
	b:=append([]byte{1,byte(len(creds.user))},[]byte(creds.user)...)
	b=append(b,byte(len(creds.password)));b=append(b,[]byte(creds.password)...)
	if e=writeAll(c,b);e!=nil{t.Fatal(e)}
	r,e=exact(c,2);want:=byte(1);if ok{want=0}
	if e!=nil||!bytes.Equal(r,[]byte{1,want}){t.Fatal("auth result",r,e)}
}
func sockRequest(t *testing.T,c net.Conn,host string,port uint16,code byte){
	t.Helper()
	p:=append([]byte{5,1,0,3,byte(len(host))},[]byte(host)...)
	p=binary.BigEndian.AppendUint16(p,port)
	if e:=writeAll(c,p);e!=nil{t.Fatal(e)}
	r,e:=exact(c,10);if e!=nil||r[0]!=5||r[1]!=code{t.Fatal("request result",r,e)}
}
func TestPrivateGatewayAuthAndVirtualRelay(t *testing.T){
	a,e:=newNode(clientIP);if e!=nil{t.Fatal(e)};defer a.close()
	b,e:=newNode(relayIP);if e!=nil{t.Fatal(e)};defer b.close()
	w,e:=newWire(a,b);if e!=nil{t.Fatal(e)};defer w.close()
	cert,roots:=testResolverCert(t)
	ln,e:=b.listen(853);if e!=nil{t.Fatal(e)};defer ln.Close()
	var queries atomic.Uint64
	go func(){for{c,e:=ln.Accept();if e!=nil{return};go fixtureDNS(c,cert,&queries)}}()
	relay,e:=b.listen(5233);if e!=nil{t.Fatal(e)};defer relay.Close()
	payload:=[]byte("private authenticated gateway over DNS and virtual TCP")
	go func(){c,e:=relay.Accept();if e!=nil{return};defer c.Close();_ = c.SetDeadline(time.Now().Add(6*time.Second))
		p:=make([]byte,len(payload));if _,e=io.ReadFull(c,p);e==nil{_ = writeAll(c,p)}}()
	resolver:=privateResolver{node:a,endpoint:netip.AddrPortFrom(relayIP,853),serverName:"resolver.test",roots:roots}
	policy:=relayPolicy{relayKey{"relay.test",5233}:struct{}{}}
	ctx,cancel:=context.WithTimeout(context.Background(),15*time.Second);defer cancel()
	creds,e:=newProxyCredentials();if e!=nil{t.Fatal(e)}
	var dials atomic.Uint64
	dial:=func(ctx context.Context,host string,port uint16)(net.Conn,error){dials.Add(1);return dialAuthorizedRelay(ctx,policy,resolver,host,port,func(ip netip.Addr)bool{return ip==relayIP})}
	open:=func()(net.Conn,<-chan struct{}){
		c,s:=net.Pipe();_ = c.SetDeadline(time.Now().Add(8*time.Second))
		done:=make(chan struct{})
		go func(){defer close(done);serveAuthorizedSOCKS(ctx,s,creds,dial)}()
		return c,done
	}
	c,done:=open()
	if e=writeAll(c,[]byte{5,1,0});e!=nil{t.Fatal(e)}
	r,e:=exact(c,2);if e!=nil||!bytes.Equal(r,[]byte{5,255}){t.Fatal("unauth method accepted",r,e)}
	c.Close();<-done
	c,done=open()
	bad:=creds;bad.password="00000000000000000000000000000000"
	sockAuth(t,c,bad,false);c.Close();<-done
	if dials.Load()!=0||queries.Load()!=0{t.Fatal("unauthenticated client reached dialer")}
	c,done=open();sockAuth(t,c,creds,true);sockRequest(t,c,"unauthorized.test",5233,4);c.Close();<-done
	if queries.Load()!=0{t.Fatal("unauthorized host reached DNS")}
	c,done=open();sockAuth(t,c,creds,true)
	// A numeric IP is rejected before the dialer even when authenticated.
	// net.Pipe is unbuffered. Send just the request header: the gateway
	// rejects ATYP before reading any address/port bytes.
	if e=writeAll(c,[]byte{5,1,0,1});e!=nil{t.Fatal(e)}
	r,e=exact(c,10);if e!=nil||r[1]!=8{t.Fatal("numeric address accepted",r,e)}
	c.Close();<-done
	if dials.Load()!=1{t.Fatal("numeric address reached dialer")}
	c,done=open();sockAuth(t,c,creds,true);sockRequest(t,c,"ReLaY.Test.",5233,0)
	if e=writeAll(c,payload);e!=nil{t.Fatal(e)}
	got,e:=exact(c,len(payload));if e!=nil||!bytes.Equal(got,payload){t.Fatal("payload",e)}
	cancel()
	select{case <-done:case <-time.After(2*time.Second):t.Fatal("active connection not closed")}
	c.Close()
	if dials.Load()!=2||queries.Load()!=1{t.Fatal("unexpected dial or DNS count")}
	if w.tx[0].Load()==0||w.rx[0].Load()==0{t.Fatal("no virtual path")}
}

func TestPrivateGatewayPublicAddressPolicy(t *testing.T){
	for _,s:=range []string{"0.0.0.0","10.0.0.1","100.64.1.1","127.0.0.1","169.254.1.1","172.16.1.1","192.0.0.1","192.0.2.1","192.168.1.1","198.18.0.1","198.51.100.1","203.0.113.1","224.0.0.1","240.0.0.1","::1","::ffff:8.8.8.8"}{
		if publicRelayIPv4(netip.MustParseAddr(s)){t.Fatal("allowed special address",s)}
	}
	if !publicRelayIPv4(netip.MustParseAddr("9.9.9.9")){t.Fatal("public IPv4 classification")}
	if g,e:=startPrivateGateway(context.Background(),privateResolver{},nil,nil);e==nil{g.close();t.Fatal("accepted missing configuration")}
}
