// Single generation of the protected gateway connected to a supplied
// native packet descriptor. A listener is not evidence that the route is
// operational: callers must separately verify real SMP, XFTP and signaling.
package main

import(
	"bytes"
	"context"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net/netip"
	"sync"
)

var appPacketIP=netip.MustParseAddr("10.77.0.2")
const maxGatewayConfig=65536
type relayDefinition struct {
	Host string `json:"host"`
	Port uint16 `json:"port"`
	Addresses []string `json:"addresses"`
}
type gatewayDefinition struct {
	ResolverAddress string `json:"resolverAddress"`
	ResolverName string `json:"resolverName"`
	ResolverCA string `json:"resolverCA"`
	Relays []relayDefinition `json:"relays"`
}
type parsedGateway struct{
	resolver privateResolver
	policy relayPolicy
	addresses relayAddresses
}
func parseGatewayConfig(data []byte)(parsedGateway,error){
	if len(data)==0||len(data)>maxGatewayConfig{return parsedGateway{},fmt.Errorf("invalid gateway config length")}
	var def gatewayDefinition
	decoder:=json.NewDecoder(bytes.NewReader(data));decoder.DisallowUnknownFields()
	if e:=decoder.Decode(&def);e!=nil{return parsedGateway{},fmt.Errorf("invalid gateway config")}
	var trailing any;if e:=decoder.Decode(&trailing);e!=io.EOF{return parsedGateway{},fmt.Errorf("excess gateway config")}
	addr,e:=netip.ParseAddrPort(def.ResolverAddress);if e!=nil||!publicRelayIPv4(addr.Addr())||addr.Port()!=853{return parsedGateway{},fmt.Errorf("resolver destination refused")}
	name,e:=canonicalRelayHost(def.ResolverName);if e!=nil||name!=def.ResolverName{return parsedGateway{},fmt.Errorf("resolver name refused")}
	// Explicit CA trust only; no implicit Android or Go system resolver trust.
	roots:=x509.NewCertPool()
	rest:=bytes.TrimSpace([]byte(def.ResolverCA));certs:=0
	for len(rest)>0{
		if !bytes.HasPrefix(rest,[]byte("-----BEGIN CERTIFICATE-----")){return parsedGateway{},fmt.Errorf("invalid resolver CA")}
		block,next:=pem.Decode(rest);if block==nil||block.Type!="CERTIFICATE"||len(block.Headers)!=0{return parsedGateway{},fmt.Errorf("invalid resolver CA")}
		c,e:=x509.ParseCertificate(block.Bytes);if e!=nil||!c.IsCA{return parsedGateway{},fmt.Errorf("invalid resolver CA")}
		roots.AddCert(c);certs++;if certs>8{return parsedGateway{},fmt.Errorf("excessive resolver CAs")}
		rest=bytes.TrimSpace(next)
	}
	if certs==0||len(def.Relays)==0||len(def.Relays)>128{return parsedGateway{},fmt.Errorf("missing route policy")}
	p:=make(relayPolicy,len(def.Relays));allowed:=make(relayAddresses,len(def.Relays));total:=0
	for _,r:=range def.Relays{
		host,e:=canonicalRelayHost(r.Host);if e!=nil||host!=r.Host||r.Port==0||len(r.Addresses)==0||len(r.Addresses)>16{return parsedGateway{},fmt.Errorf("invalid relay")}
		key:=relayKey{host,r.Port};if _,seen:=p[key];seen{return parsedGateway{},fmt.Errorf("duplicate relay")}
		p[key]=struct{}{};ips:=make(map[netip.Addr]struct{},len(r.Addresses))
		for _,s:=range r.Addresses{
			ip,e:=netip.ParseAddr(s);if e!=nil||!publicRelayIPv4(ip){return parsedGateway{},fmt.Errorf("disallowed relay IP")}
			if _,seen:=ips[ip];seen{return parsedGateway{},fmt.Errorf("duplicate relay IP")}
			ips[ip]=struct{}{};total++;if total>256{return parsedGateway{},fmt.Errorf("excess addresses")}
		}
		allowed[key]=ips
	}
	return parsedGateway{resolver:privateResolver{endpoint:addr,serverName:name,roots:roots},policy:p,addresses:allowed},nil
}

type gatewaySession struct {
	node *virtualNode
	wire *packetWire
	proxy *privateGateway
	closeOnce sync.Once
}
func openGatewaySession(ctx context.Context,fd int,data []byte)(*gatewaySession,error){
	p,e:=parseGatewayConfig(data);if e!=nil{return nil,e}
	node,e:=newNode(appPacketIP);if e!=nil{return nil,e}
	wire,e:=attachPrivateFD(node,fd);if e!=nil{node.close();return nil,e}
	p.resolver.node=node
	proxy,e:=startPrivateGateway(ctx,p.resolver,p.policy,p.addresses);if e!=nil{wire.close();node.close();return nil,e}
	return &gatewaySession{node:node,wire:wire,proxy:proxy},nil
}
func(g *gatewaySession)close(){
	g.closeOnce.Do(func(){g.proxy.close();g.wire.close();g.node.close()})
}
