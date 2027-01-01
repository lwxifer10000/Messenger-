// Authenticated SOCKS5 gateway for the experimental app-scoped route.
// The only destination dialer supplied by the production-shaped constructor
// is dialAuthorizedRelay (virtual TCP + authenticated private DNS).
package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"time"
)

type proxyCredentials struct { user, password string }
func newProxyCredentials() (proxyCredentials,error) {
	var secret [32]byte
	if _,err:=rand.Read(secret[:]);err!=nil{return proxyCredentials{},err}
	return proxyCredentials{hex.EncodeToString(secret[:16]),hex.EncodeToString(secret[16:])},nil
}

func equalSecret(actual []byte,expected string) int {
	a,b:=sha256.Sum256(actual),sha256.Sum256([]byte(expected))
	return subtle.ConstantTimeCompare(a[:],b[:])
}

func privateRequest(c net.Conn, creds proxyCredentials)(string,uint16,error) {
	if len(creds.user)!=32||len(creds.password)!=32{return "",0,fmt.Errorf("missing gateway credential")}
	h,e:=exact(c,2);if e!=nil||h[0]!=5||h[1]==0{return "",0,fmt.Errorf("SOCKS greeting")}
	methods,e:=exact(c,int(h[1]));if e!=nil{return "",0,e}
	selected:=byte(255)
	for _,m:=range methods{if m==2{selected=2}}
	if e=writeAll(c,[]byte{5,selected});e!=nil||selected!=2{return "",0,fmt.Errorf("authentication required")}
	h,e=exact(c,2);if e!=nil||h[0]!=1||h[1]==0{return "",0,fmt.Errorf("SOCKS auth")}
	u,e:=exact(c,int(h[1]));if e!=nil{return "",0,e}
	n,e:=exact(c,1);if e!=nil||n[0]==0{return "",0,fmt.Errorf("SOCKS auth")}
	p,e:=exact(c,int(n[0]));if e!=nil{return "",0,e}
	ok:=equalSecret(u,creds.user)&equalSecret(p,creds.password)
	if ok!=1{_ = writeAll(c,[]byte{1,1});return "",0,fmt.Errorf("authentication rejected")}
	if e=writeAll(c,[]byte{1,0});e!=nil{return "",0,e}
	h,e=exact(c,4);if e!=nil||h[0]!=5||h[2]!=0{return "",0,fmt.Errorf("SOCKS request")}
	if h[1]!=1{reply(c,7);return "",0,fmt.Errorf("CONNECT only")}
	// Never accept a raw IP, IPv6, UDP associate or arbitrary local target.
	if h[3]!=3{reply(c,8);return "",0,fmt.Errorf("public DNS name required")}
	n,e=exact(c,1);if e!=nil||n[0]==0{return "",0,fmt.Errorf("empty destination")}
	name,e:=exact(c,int(n[0]));if e!=nil{return "",0,e}
	portBytes,e:=exact(c,2);if e!=nil{return "",0,e}
	host,e:=canonicalRelayHost(string(name));port:=binary.BigEndian.Uint16(portBytes)
	if e!=nil||port==0{reply(c,2);return "",0,fmt.Errorf("destination refused")}
	return host,port,nil
}

// Only the test can substitute a dialer; the constructor below never
// accesses net.Dial, net.Resolver or an Internet socket.
type relayDial func(context.Context,string,uint16)(net.Conn,error)
func serveAuthorizedSOCKS(ctx context.Context,c net.Conn,creds proxyCredentials,dial relayDial) {
	defer c.Close()
	cancelClient:=context.AfterFunc(ctx,func(){_ = c.Close()});defer cancelClient()
	_ = c.SetDeadline(time.Now().Add(10*time.Second))
	host,port,e:=privateRequest(c,creds);if e!=nil||ctx.Err()!=nil{return}
	dialCtx,cancel:=context.WithTimeout(ctx,20*time.Second)
	remote,e:=dial(dialCtx,host,port);cancel()
	if e!=nil{reply(c,4);return}
	defer remote.Close()
	cancelRemote:=context.AfterFunc(ctx,func(){_ = remote.Close()});defer cancelRemote()
	if ctx.Err()!=nil{return}
	// Report success only after the actual protected TCP connect.
	if e=writeAll(c,[]byte{5,0,0,1,127,0,0,1,0,0});e!=nil{return}
	_ = c.SetDeadline(time.Time{})
	splice(c,remote,nil,nil)
}

type privateGateway struct {
	listener net.Listener
	creds proxyCredentials
	cancel context.CancelFunc
	done chan struct{}
	once sync.Once
}
func (g *privateGateway) address() string {
	// Exact SimpleX SocksProxyWithAuth encoding. Keep this value in memory;
	// never include it in diagnostics or persisted logs.
	return g.creds.user+":"+g.creds.password+"@"+g.listener.Addr().String()
}
func (g *privateGateway) close() {
	g.once.Do(func(){g.cancel();_ = g.listener.Close();<-g.done})
}

type relayAddresses map[relayKey]map[netip.Addr]struct{}
func startPrivateGateway(parent context.Context,resolver privateResolver,policy relayPolicy,allowed relayAddresses)(*privateGateway,error){
	if parent.Err()!=nil||resolver.node==nil||resolver.roots==nil||len(policy)==0||len(policy)>128||len(allowed)!=len(policy){
		return nil,fmt.Errorf("missing verified route configuration")
	}
	// Copy the authorization data. A route generation is immutable: policy
	// change requires closing the old listener/connections and new credentials.
	p:=make(relayPolicy,len(policy));ips:=make(relayAddresses,len(policy))
	total:=0
	for key:=range policy{
		host,e:=canonicalRelayHost(key.host);if e!=nil||host!=key.host||key.port==0{return nil,fmt.Errorf("invalid relay policy")}
		addresses,ok:=allowed[key];if !ok||len(addresses)==0||len(addresses)>16{return nil,fmt.Errorf("missing relay address policy")}
		total+=len(addresses);if total>256{return nil,fmt.Errorf("excess relay addresses")}
		approved:=make(map[netip.Addr]struct{},len(addresses))
		for ip:=range addresses{if !publicRelayIPv4(ip){return nil,fmt.Errorf("non-public relay address")};approved[ip]=struct{}{}}
		p[key]=struct{}{};ips[key]=approved
	}
	if !publicRelayIPv4(resolver.endpoint.Addr())||resolver.endpoint.Port()!=853{return nil,fmt.Errorf("unverified resolver address")}
	if _,e:=canonicalRelayHost(resolver.serverName);e!=nil{return nil,e}
	resolver.roots=resolver.roots.Clone()
	// Explicit loopback bind; no externally accessible SOCKS service.
	l,e:=net.Listen("tcp4","127.0.0.1:0");if e!=nil{return nil,e}
	creds,e:=newProxyCredentials();if e!=nil{l.Close();return nil,e}
	ctx,cancel:=context.WithCancel(parent)
	g:=&privateGateway{listener:l,creds:creds,cancel:cancel,done:make(chan struct{})}
	dial:=func(ctx context.Context,host string,port uint16)(net.Conn,error){
		approved:=ips[relayKey{host,port}]
		return dialAuthorizedRelay(ctx,p,resolver,host,port,func(ip netip.Addr)bool{_,ok:=approved[ip];return ok})
	}
	go func(){
		defer close(g.done)
		var workers sync.WaitGroup
		slots:=make(chan struct{},64)
		stopAccept:=context.AfterFunc(ctx,func(){_ = l.Close()});defer stopAccept()
		for {
			c,e:=l.Accept();if e!=nil{break}
			select{
			case slots<-struct{}{}:
				workers.Add(1)
				go func(){defer workers.Done();defer func(){<-slots}();serveAuthorizedSOCKS(ctx,c,creds,dial)}()
			default:_ = c.Close()
			}
		}
		cancel();workers.Wait()
	}()
	return g,nil
}

// No IPv4 special-purpose ranges (including CGNAT, link-local, private,
// documentation, benchmarking, multicast, reserved and protocol-assigned).
// Only explicitly approved global IPv4 addresses can reach the virtual dialer.
var forbiddenIPv4=[]netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),netip.MustParsePrefix("10.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),netip.MustParsePrefix("127.0.0.0/8"),
	netip.MustParsePrefix("169.254.0.0/16"),netip.MustParsePrefix("172.16.0.0/12"),
	netip.MustParsePrefix("192.0.0.0/24"),netip.MustParsePrefix("192.0.2.0/24"),
	netip.MustParsePrefix("192.88.99.0/24"),netip.MustParsePrefix("192.168.0.0/16"),
	netip.MustParsePrefix("198.18.0.0/15"),netip.MustParsePrefix("198.51.100.0/24"),
	netip.MustParsePrefix("203.0.113.0/24"),netip.MustParsePrefix("224.0.0.0/4"),
	netip.MustParsePrefix("240.0.0.0/4"),
}
func publicRelayIPv4(ip netip.Addr)bool{
	if !ip.Is4()||!ip.IsGlobalUnicast(){return false}
	for _,p:=range forbiddenIPv4{if p.Contains(ip){return false}}
	return true
}
