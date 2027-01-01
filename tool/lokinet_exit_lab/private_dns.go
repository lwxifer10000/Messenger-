// Protected relay resolution through the *virtual* TCP stack only.
// No net.Resolver, net.Dial, libc DNS, plaintext UDP or fallback path.
package main

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

const maxDNSFrame=8192

func canonicalRelayHost(name string)(string,error){
	if name=="" || len(name)>254{return "",fmt.Errorf("invalid relay host")}
	name=strings.ToLower(strings.TrimSuffix(name,"."))
	if _,err:=netip.ParseAddr(name);err==nil{return "",fmt.Errorf("IP literal not allowed")}
	if len(name)>253||!strings.Contains(name,".")||strings.HasSuffix(name,".onion")||
		strings.HasSuffix(name,".loki")||strings.HasSuffix(name,".local")||
		strings.HasSuffix(name,".localhost"){return "",fmt.Errorf("not a public DNS name")}
	for _,label:=range strings.Split(name,"."){
		if len(label)==0||len(label)>63||label[0]=='-'||label[len(label)-1]=='-'{return "",fmt.Errorf("invalid DNS label")}
		for _,c:=range []byte(label){
			if !(c>='a'&&c<='z'||c>='0'&&c<='9'||c=='-'){return "",fmt.Errorf("invalid DNS character")}
		}
	}
	return name,nil
}
type relayKey struct{host string;port uint16}
type relayPolicy map[relayKey]struct{}
func (p relayPolicy) allows(host string,port uint16)(string,bool){
	h,e:=canonicalRelayHost(host);if e!=nil||port==0{return "",false}
	_,ok:=p[relayKey{h,port}];return h,ok
}
type privateResolver struct {
	node *virtualNode
	endpoint netip.AddrPort
	serverName string
	roots *x509.CertPool
}
func readDNSFrame(c net.Conn)([]byte,error){
	h,e:=exact(c,2);if e!=nil{return nil,e}
	n:=int(binary.BigEndian.Uint16(h));if n<12||n>maxDNSFrame{return nil,fmt.Errorf("invalid DNS frame size")}
	return exact(c,n)
}
func writeDNSFrame(c net.Conn,data []byte)error{
	if len(data)<12||len(data)>maxDNSFrame{return fmt.Errorf("invalid DNS message")}
	frame:=make([]byte,len(data)+2);binary.BigEndian.PutUint16(frame,uint16(len(data)));copy(frame[2:],data)
	return writeAll(c,frame)
}
func dnsAnswer(msg *dnsmessage.Message,id uint16,question dnsmessage.Question)([]netip.Addr,error){
	if msg.Header.ID!=id||!msg.Header.Response||msg.Header.OpCode!=0||msg.Header.Truncated||
		msg.Header.RCode!=dnsmessage.RCodeSuccess||len(msg.Questions)!=1||
		!strings.EqualFold(msg.Questions[0].Name.String(),question.Name.String())||
		msg.Questions[0].Type!=question.Type||msg.Questions[0].Class!=question.Class{
		return nil,fmt.Errorf("unmatched or unsuccessful DNS answer")
	}
	// Read only A/CNAME answer records in the authorized question's chain.
	// Ignore unsolicited addresses, additional records and unrelated names.
	names:=make(map[string]string);addresses:=make(map[string][]netip.Addr)
	for _,rr:=range msg.Answers{
		if rr.Header.Class!=dnsmessage.ClassINET{continue}
		owner,e:=canonicalRelayHost(rr.Header.Name.String());if e!=nil{continue}
		switch body:=rr.Body.(type){
		case *dnsmessage.CNAMEResource:
			if rr.Header.Type!=dnsmessage.TypeCNAME{continue}
			target,e:=canonicalRelayHost(body.CNAME.String());if e!=nil{return nil,e}
			if previous,ok:=names[owner];ok&&previous!=target{return nil,fmt.Errorf("ambiguous CNAME")}
			names[owner]=target
		case *dnsmessage.AResource:
			if rr.Header.Type!=dnsmessage.TypeA{continue}
			addresses[owner]=append(addresses[owner],netip.AddrFrom4(body.A))
		}
	}
	owner,e:=canonicalRelayHost(question.Name.String());if e!=nil{return nil,e}
	seen:=map[string]bool{}
	for i:=0;i<8;i++{
		if seen[owner]{return nil,fmt.Errorf("CNAME loop")};seen[owner]=true
		if to,ok:=names[owner];ok{
			if len(addresses[owner])>0{return nil,fmt.Errorf("conflicting DNS records")}
			owner=to;continue
		}
		a:=addresses[owner]
		if len(a)==0||len(a)>16{return nil,fmt.Errorf("missing or excessive A records")}
		return a,nil
	}
	return nil,fmt.Errorf("excessive CNAME chain")
}
func (r privateResolver) resolveA(ctx context.Context,host string)([]netip.Addr,error){
	h,e:=canonicalRelayHost(host);if e!=nil{return nil,e}
	sni,e:=canonicalRelayHost(r.serverName)
	if e!=nil||r.node==nil||r.roots==nil||!r.endpoint.Addr().Is4()||r.endpoint.Port()==0{return nil,fmt.Errorf("unverified DNS resolver configuration")}
	ctx,cancel:=context.WithTimeout(ctx,8*time.Second);defer cancel()
	raw,e:=r.node.dial(ctx,r.endpoint);if e!=nil{return nil,e};defer raw.Close()
	// Explicit destination IP, explicit CA trust + DNS name; no system dialer.
	c:=tls.Client(raw,&tls.Config{ServerName:sni,RootCAs:r.roots,MinVersion:tls.VersionTLS12})
	deadline,_:=ctx.Deadline();_ = c.SetDeadline(deadline)
	stop:=context.AfterFunc(ctx,func(){_ = raw.Close()});defer stop()
	if e=c.HandshakeContext(ctx);e!=nil{return nil,e}
	qname,e:=dnsmessage.NewName(h+".");if e!=nil{return nil,e}
	var idBytes [2]byte;if _,e=rand.Read(idBytes[:]);e!=nil{return nil,e}
	id:=binary.BigEndian.Uint16(idBytes[:])
	q:=dnsmessage.Question{Name:qname,Type:dnsmessage.TypeA,Class:dnsmessage.ClassINET}
	msg:=dnsmessage.Message{Header:dnsmessage.Header{ID:id,RecursionDesired:true},Questions:[]dnsmessage.Question{q}}
	wire,e:=msg.Pack();if e!=nil{return nil,e}
	if e=writeDNSFrame(c,wire);e!=nil{return nil,e}
	wire,e=readDNSFrame(c);if e!=nil{return nil,e}
	var response dnsmessage.Message;if e=response.Unpack(wire);e!=nil{return nil,e}
	return dnsAnswer(&response,id,q)
}
// A public relay destination must be explicitly permitted by both the
// authenticated server descriptor and a separate verified address policy.
// Fail closed when DNS is untrustworthy, no route or a forbidden address is
// returned. Never substitute Tor/direct here: fallback belongs to the app.
func dialAuthorizedRelay(ctx context.Context,p relayPolicy,resolver privateResolver,
	host string,port uint16,allowAddress func(netip.Addr)bool)(net.Conn,error){
	h,ok:=p.allows(host,port);if !ok||allowAddress==nil{return nil,fmt.Errorf("relay destination refused")}
	addresses,e:=resolver.resolveA(ctx,h);if e!=nil{return nil,e}
	for _,ip:=range addresses{if !ip.Is4()||!allowAddress(ip){return nil,fmt.Errorf("DNS address disallowed")}}
	ctx,cancel:=context.WithTimeout(ctx,12*time.Second);defer cancel()
	for _,ip:=range addresses{
		if c,err:=resolver.node.dial(ctx,netip.AddrPortFrom(ip,port));err==nil{return c,nil}
		if ctx.Err()!=nil{break}
	}
	return nil,fmt.Errorf("relay unreachable through virtual stack")
}
