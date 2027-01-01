package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"io"
	"math/big"
	"net"
	"net/netip"
	"os"
	"fmt"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"golang.org/x/sys/unix"
)

func testResolverCert(t *testing.T)(tls.Certificate,*x509.CertPool){
	t.Helper()
	key,e:=ecdsa.GenerateKey(elliptic.P256(),rand.Reader);if e!=nil{t.Fatal(e)}
	cert:=x509.Certificate{SerialNumber:big.NewInt(1),Subject:pkix.Name{CommonName:"resolver.test"},
		DNSNames:[]string{"resolver.test"},NotBefore:time.Now().Add(-time.Hour),NotAfter:time.Now().Add(time.Hour),
		KeyUsage:x509.KeyUsageDigitalSignature|x509.KeyUsageCertSign,ExtKeyUsage:[]x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid:true,IsCA:true}
	der,e:=x509.CreateCertificate(rand.Reader,&cert,&cert,&key.PublicKey,key);if e!=nil{t.Fatal(e)}
	parsed,e:=x509.ParseCertificate(der);if e!=nil{t.Fatal(e)}
	roots:=x509.NewCertPool();roots.AddCert(parsed)
	return tls.Certificate{Certificate:[][]byte{der},PrivateKey:key},roots
}
func fixtureDNS(c net.Conn,cert tls.Certificate,queries *atomic.Uint64){fixtureDNSFor(c,cert,queries,relayIP)}
func fixtureDNSFor(c net.Conn,cert tls.Certificate,queries *atomic.Uint64,answerIP netip.Addr){
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(10*time.Second))
	tc:=tls.Server(c,&tls.Config{Certificates:[]tls.Certificate{cert},MinVersion:tls.VersionTLS12})
	if tc.Handshake()!=nil{return}
	p,e:=readDNSFrame(tc);if e!=nil{return}
	var msg dnsmessage.Message;if msg.Unpack(p)!=nil||len(msg.Questions)!=1{return}
	queries.Add(1)
	q:=msg.Questions[0];alias,_:=dnsmessage.NewName("alias.relay.test.")
	answer:=dnsmessage.Message{Header:dnsmessage.Header{ID:msg.Header.ID,Response:true,RecursionAvailable:true},Questions:msg.Questions}
	switch q.Name.String(){
	case "wrongid.relay.test.":answer.Header.ID++
	case "missing.relay.test.":answer.Header.RCode=dnsmessage.RCodeNameError
	default:
		answer.Answers=[]dnsmessage.Resource{
			{Header:dnsmessage.ResourceHeader{Name:q.Name,Type:dnsmessage.TypeCNAME,Class:dnsmessage.ClassINET,TTL:10},Body:&dnsmessage.CNAMEResource{CNAME:alias}},
			{Header:dnsmessage.ResourceHeader{Name:alias,Type:dnsmessage.TypeA,Class:dnsmessage.ClassINET,TTL:10},Body:&dnsmessage.AResource{A:answerIP.As4()}},
			// A foreign record must not become an authorized relay IP.
			{Header:dnsmessage.ResourceHeader{Name:dnsmessage.MustNewName("unrelated.relay.test."),Type:dnsmessage.TypeA,Class:dnsmessage.ClassINET,TTL:10},Body:&dnsmessage.AResource{A:[4]byte{127,0,0,1}}},
		}
	}
	p,e=answer.Pack();if e==nil{_ = writeDNSFrame(tc,p)}
}
func TestPrivateDescriptorDNSAndRelay(t *testing.T){
	a,e:=newNode(clientIP);if e!=nil{t.Fatal(e)};defer a.close()
	b,e:=newNode(relayIP);if e!=nil{t.Fatal(e)};defer b.close()
	fds,e:=unix.Socketpair(unix.AF_UNIX,unix.SOCK_DGRAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC,0);if e!=nil{t.Fatal(e)}
	defer func(){for _,fd:=range fds{if fd>=0{_ = unix.Close(fd)}}}()
	wa,e:=attachPrivateFD(a,fds[0]);if e!=nil{t.Fatal(e)};defer wa.close()
	wb,e:=attachPrivateFD(b,fds[1]);if e!=nil{t.Fatal(e)};defer wb.close()
	// Borrowed descriptor remains the native caller's property; Go uses dup.
	for i,fd:=range fds{_ = unix.Close(fd);fds[i]=-1}
	cert,roots:=testResolverCert(t)
	ln,e:=b.listen(853);if e!=nil{t.Fatal(e)};defer ln.Close()
	var queries atomic.Uint64
	go func(){for{c,e:=ln.Accept();if e!=nil{return};go fixtureDNS(c,cert,&queries)}}()
	relay,e:=b.listen(5233);if e!=nil{t.Fatal(e)};defer relay.Close()
	payload:=[]byte("XFTP relay over authenticated private DNS and virtual TCP")
	serverDone:=make(chan error,1)
	go func(){c,e:=relay.Accept();if e!=nil{serverDone<-e;return};defer c.Close()
		_ = c.SetDeadline(time.Now().Add(8*time.Second))
		p:=make([]byte,len(payload));_,e=io.ReadFull(c,p)
		if e==nil{e=writeAll(c,p)};serverDone<-e}()
	r:=privateResolver{node:a,endpoint:netip.AddrPortFrom(relayIP,853),serverName:"resolver.test",roots:roots}
	p:=relayPolicy{relayKey{"relay.test",5233}:struct{}{}}
	ctx,cancel:=context.WithTimeout(context.Background(),25*time.Second);defer cancel()
	allow:=func(ip netip.Addr)bool{return ip==relayIP}
	if c,e:=dialAuthorizedRelay(ctx,p,r,"unapproved.test",5233,allow);e==nil{c.Close();t.Fatal("unapproved name")}
	if c,e:=dialAuthorizedRelay(ctx,p,r,"relay.test",5223,allow);e==nil{c.Close();t.Fatal("unapproved port")}
	if queries.Load()!=0{t.Fatal("denied destination reached resolver")}
	c,e:=dialAuthorizedRelay(ctx,p,r,"Relay.Test.",5233,allow);if e!=nil{t.Fatal(e)}
	_ = c.SetDeadline(time.Now().Add(5*time.Second))
	if e=writeAll(c,payload);e!=nil{c.Close();t.Fatal(e)}
	got:=make([]byte,len(payload));_,e=io.ReadFull(c,got);c.Close()
	if e!=nil||!bytes.Equal(got,payload){t.Fatal("relay mismatch",e)}
	if e=<-serverDone;e!=nil{t.Fatal(e)}
	if c,e=dialAuthorizedRelay(ctx,p,r,"relay.test",5233,func(netip.Addr)bool{return false});e==nil{c.Close();t.Fatal("disallowed DNS address")}
	if _,e=r.resolveA(ctx,"wrongid.relay.test");e==nil{t.Fatal("accepted wrong transaction")}
	if _,e=r.resolveA(ctx,"missing.relay.test");e==nil{t.Fatal("accepted NXDOMAIN")}
	bad:=r;bad.serverName="wrong.test"
	if _,e=bad.resolveA(ctx,"relay.test");e==nil{t.Fatal("accepted invalid TLS name")}
	bad=r;bad.roots=x509.NewCertPool()
	if _,e=bad.resolveA(ctx,"relay.test");e==nil{t.Fatal("accepted untrusted CA")}
	bad=r;bad.roots=nil
	if _,e=bad.resolveA(ctx,"relay.test");e==nil{t.Fatal("accepted implicit host trust")}
	if wa.tx[0].Load()==0||wa.rx[0].Load()==0||wb.tx[0].Load()==0||wb.rx[0].Load()==0{t.Fatal("no private packet evidence")}
	wa.close();wa.close();wb.close()
	t.Log("verified external FD handoff, DoT trust / SNI, CNAME, relay allowlist, negative DNS answers and protected TCP")
}
func TestPrivateDescriptorRejectsOtherSockets(t *testing.T){
	n,e:=newNode(clientIP);if e!=nil{t.Fatal(e)};defer n.close()
	for _,kind:=range []int{unix.SOCK_STREAM|unix.SOCK_NONBLOCK,unix.SOCK_DGRAM}{
		fds,e:=unix.Socketpair(unix.AF_UNIX,kind|unix.SOCK_CLOEXEC,0);if e!=nil{t.Fatal(e)}
		if w,e:=attachPrivateFD(n,fds[0]);e==nil{w.close();t.Fatal("accepted wrong type/blocking socket")}
		_ = unix.Close(fds[0]);_ = unix.Close(fds[1])
	}
	// Named abstract sockets, even connected ones, are not private pairs.
	named,e:=unix.Socketpair(unix.AF_UNIX,unix.SOCK_DGRAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC,0);if e!=nil{t.Fatal(e)}
	defer unix.Close(named[0]);defer unix.Close(named[1])
	name:=fmt.Sprintf("@messenger-lab-%d",os.Getpid())
	if e=unix.Bind(named[0],&unix.SockaddrUnix{Name:name});e!=nil{t.Fatal(e)}
	for _,fd:=range named{if w,e:=attachPrivateFD(n,fd);e==nil{w.close();t.Fatal("accepted named abstract address")}}
	fd,e:=unix.Socket(unix.AF_INET,unix.SOCK_DGRAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC,0)
	if e==nil{defer unix.Close(fd);if w,e:=attachPrivateFD(n,fd);e==nil{w.close();t.Fatal("accepted IP socket")}}
	for _,host:=range []string{"127.0.0.1","abc.onion","xyz.loki","host.local","foo..bar","-bad.test","foo/bar.test","foo.test:443"}{
		if _,e:=canonicalRelayHost(host);e==nil{t.Fatal("unsafe name",host)}
	}
}
