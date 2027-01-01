// Disposable offline-only fixture: public destinations and DNS are refused.
// The remote virtual endpoint maps to the two EXISTING local SimpleX test
// servers, so the real SDK's TLS, SMP and XFTP bytes cross the packet wire.
// Never include this fixture in the Android application.
package main

import (
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net"
	"net/netip"
	"os"
	"os/signal"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

var clientIP=netip.MustParseAddr("192.0.2.1")
var relayIP=netip.MustParseAddr("192.0.2.2")
type rule struct{ host string; port,virtual uint16 }
var rules=[]rule{{"127.0.0.1",5223,5223},{"127.0.0.1",5233,5233},{"127.0.0.2",5223,15223},{"127.0.0.2",5233,15233}}
func lookup(host string,port uint16)(rule,bool){
	for _,r:=range rules {if r.host==host && r.port==port{return r,true}}
	return rule{},false
}
func exact(c net.Conn,n int)([]byte,error){p:=make([]byte,n);_,e:=io.ReadFull(c,p);return p,e}
func writeAll(c net.Conn,p []byte) error {
	for len(p)>0 {n,e:=c.Write(p); if e!=nil{return e};if n==0{return io.ErrShortWrite};p=p[n:]}
	return nil
}
func reply(c net.Conn,code byte) { _ = writeAll(c,[]byte{5,code,0,1,127,0,0,1,0,0}) }
func socksHandshake(c net.Conn)(rule,error) {
	head,e:=exact(c,2); if e!=nil || head[0]!=5 || head[1]==0{return rule{},fmt.Errorf("SOCKS greeting")}
	methods,e:=exact(c,int(head[1]));if e!=nil{return rule{},e}
	strictUser,strictPass:=os.Getenv("MESSENGER_LAB_AUTH_USER"),os.Getenv("MESSENGER_LAB_AUTH_PASS")
	strict:=strictUser!=""||strictPass!=""
	if strict&&(len(strictUser)!=32||len(strictPass)!=32){return rule{},fmt.Errorf("invalid fixture credential")}
	method:=byte(255)
	for _,m:=range methods { if m==0&&!strict {method=0}; if m==2 {method=2;break} }
	if e=writeAll(c,[]byte{5,method});e!=nil{return rule{},e}
	if method==255{return rule{},fmt.Errorf("no lab method")}
	if method==2 {
		h,e:=exact(c,2);if e!=nil||h[0]!=1{return rule{},fmt.Errorf("invalid lab auth")}
		u,e:=exact(c,int(h[1]));if e!=nil{return rule{},e}
		n,e:=exact(c,1);if e!=nil{return rule{},fmt.Errorf("invalid lab password")}
		p,e:=exact(c,int(n[0]));if e!=nil{return rule{},e}
		// Dedicated test mode exercises the exact SDK credential encoding.
		if strict&&(equalSecret(u,strictUser)&equalSecret(p,strictPass))!=1{
			_ = writeAll(c,[]byte{1,1});return rule{},fmt.Errorf("fixture auth rejected")
		}
		if e=writeAll(c,[]byte{1,0});e!=nil{return rule{},e}
	}
	h,e:=exact(c,4);if e!=nil||h[0]!=5||h[2]!=0{return rule{},fmt.Errorf("invalid request")}
	if h[1]!=1{reply(c,7);return rule{},fmt.Errorf("CONNECT only")}
	var host string
	switch h[3]{
	case 1:
		ip,e:=exact(c,4);if e!=nil{return rule{},e};host=net.IP(ip).String()
	case 3:
		n,e:=exact(c,1);if e!=nil||n[0]==0{return rule{},fmt.Errorf("invalid domain")}
		p,e:=exact(c,int(n[0]));if e!=nil{return rule{},e};host=string(p)
	default:reply(c,8);return rule{},fmt.Errorf("unsupported address")
	}
	p,e:=exact(c,2);if e!=nil{return rule{},e}
	if r,ok:=lookup(host,binary.BigEndian.Uint16(p));ok{return r,nil}
	reply(c,2);return rule{},fmt.Errorf("destination refused by isolated lab")
}
type countingWriter struct{dst io.Writer; total *atomic.Uint64}
func (w countingWriter) Write(p []byte)(int,error){
	n,e:=w.dst.Write(p);if w.total!=nil && n>0{w.total.Add(uint64(n))};return n,e
}
func splice(a,b net.Conn,up,down *atomic.Uint64) {
	var wg sync.WaitGroup
	pump:=func(dst,src net.Conn,count *atomic.Uint64){
		defer wg.Done(); _,e:=io.Copy(countingWriter{dst,count},src)
		if e!=nil {a.Close();b.Close();return}
		if half,ok:=dst.(interface{CloseWrite()error});ok{_ = half.CloseWrite()}else{dst.Close()}
	}
	wg.Add(2);go pump(b,a,up);go pump(a,b,down);wg.Wait()
}
type counts struct{accepted,handshakeFailed,dialFailed atomic.Uint64; smp,xftp atomic.Uint64; smpUp,smpDown,xftpUp,xftpDown atomic.Uint64}
func serveProxy(ctx context.Context,n *virtualNode,c net.Conn,stats *counts){
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(10*time.Second))
	stats.accepted.Add(1)
	r,e:=socksHandshake(c);if e!=nil{stats.handshakeFailed.Add(1);log.Printf("fixture SOCKS negotiation refused: %v",e);return}
	dialCtx,cancel:=context.WithTimeout(ctx,10*time.Second);defer cancel()
	remote,e:=n.dial(dialCtx,netip.AddrPortFrom(relayIP,r.virtual));if e!=nil{stats.dialFailed.Add(1);log.Printf("virtual TCP dial failed: %v",e);reply(c,4);return}
	defer remote.Close()
	// Success means a real virtual TCP handshake, not a local listener only.
	reply(c,0);_ = c.SetDeadline(time.Time{})
	if r.port==5223 {
		stats.smp.Add(1);splice(c,remote,&stats.smpUp,&stats.smpDown)
	}else{
		stats.xftp.Add(1);splice(c,remote,&stats.xftpUp,&stats.xftpDown)
	}
}
func serveFixture(ctx context.Context,l net.Listener,r rule){
	for{
		c,e:=l.Accept();if e!=nil{return}
		go func(){
			defer c.Close()
			// This is the simulated EXIT's *test backend*, not the client
			// dialer. Only fixed loopback destinations are ever reachable.
			d:=net.Dialer{Timeout:5*time.Second}
			target:=net.JoinHostPort(r.host,fmt.Sprint(r.port))
			s,e:=d.DialContext(ctx,"tcp4",target);if e!=nil{return}
			defer s.Close()
			splice(c,s,nil,nil)
		}()
	}
}
func main(){
	if len(os.Args)!=2 || os.Args[1]!="--isolated-fixture"{log.Fatal("not a production proxy")}
	// Require the CI harness network namespace and no other interface.
	ifs,e:=net.Interfaces();if e!=nil||len(ifs)!=1||ifs[0].Name!="lo"{log.Fatal("loopback-only network namespace required")}
	ctx,stop:=signal.NotifyContext(context.Background(),syscall.SIGTERM,syscall.SIGINT);defer stop()
	a,e:=newNode(clientIP);if e!=nil{log.Fatal(e)};defer a.close()
	b,e:=newNode(relayIP);if e!=nil{log.Fatal(e)};defer b.close()
	w,e:=newWire(a,b);if e!=nil{log.Fatal(e)};defer w.close()
	for _,r:=range rules{
		l,e:=b.listen(r.virtual);if e!=nil{log.Fatal(e)}
		defer l.Close();go serveFixture(ctx,l,r)
	}
	l,e:=net.Listen("tcp4","127.0.0.1:9150");if e!=nil{log.Fatal(e)}
	defer l.Close()
	stats:=&counts{}
	var clients sync.WaitGroup
	slots:=make(chan struct{},128)
	go func(){<-ctx.Done();l.Close()}()
	log.Print("userspace packet fixture ready (no public network)")
	for {
		c,e:=l.Accept();if e!=nil{break}
		select{
		case slots<-struct{}{}:
			clients.Add(1);go func(){defer clients.Done();defer func(){<-slots}();serveProxy(ctx,a,c,stats)}()
		default:c.Close()
		}
	}
	// The Flutter SDK has closed connections before termination. Bound the
	// lab shutdown even if an old fixture socket is still open.
	done:=make(chan struct{});go func(){clients.Wait();close(done)}()
	select{case <-done:case <-time.After(5*time.Second):log.Print("clients not drained; refusing verification")}
	log.Printf("packet-wire: accepted=%d handshake_failed=%d dial_failed=%d tx=%d,%d rx=%d,%d drops=%d smp=%d xftp=%d smp_bytes=%d,%d xftp_bytes=%d,%d",stats.accepted.Load(),stats.handshakeFailed.Load(),stats.dialFailed.Load(),w.tx[0].Load(),w.tx[1].Load(),w.rx[0].Load(),w.rx[1].Load(),w.drops.Load(),stats.smp.Load(),stats.xftp.Load(),stats.smpUp.Load(),stats.smpDown.Load(),stats.xftpUp.Load(),stats.xftpDown.Load())
	if w.rx[0].Load()==0||w.rx[1].Load()==0||stats.smpUp.Load()==0||stats.smpDown.Load()==0||stats.xftpUp.Load()==0||stats.xftpDown.Load()==0{os.Exit(1)}
}
