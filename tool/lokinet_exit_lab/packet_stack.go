// Package main: isolated userspace TCP packet-path experiment. In the
// client path the only TCP endpoint is gVisor; it never uses net.Dial.
package main

import (
	"context"
	"encoding/binary"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"golang.org/x/sys/unix"
	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/icmp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
)

const mtu = 1400

type virtualNode struct {
	stack *stack.Stack
	link *channel.Endpoint
	ip netip.Addr
}
func newNode(ip netip.Addr) (*virtualNode,error) {
	if !ip.Is4() { return nil, fmt.Errorf("IPv4 only") }
	s := stack.New(stack.Options{
		NetworkProtocols: []stack.NetworkProtocolFactory{ipv4.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol,udp.NewProtocol,icmp.NewProtocol4},
		HandleLocal: true,
	})
	e := channel.New(256,mtu,"")
	n := &virtualNode{stack:s,link:e,ip:ip}
	if err := s.CreateNIC(1,e); err != nil { n.close(); return nil,fmt.Errorf("NIC: %s",err) }
	addr:=tcpip.ProtocolAddress{Protocol:ipv4.ProtocolNumber,AddressWithPrefix:tcpip.AddrFromSlice(ip.AsSlice()).WithPrefix()}
	if err:=s.AddProtocolAddress(1,addr,stack.AddressProperties{}); err!=nil { n.close(); return nil,fmt.Errorf("address: %s",err) }
	s.AddRoute(tcpip.Route{Destination:header.IPv4EmptySubnet,NIC:1})
	return n,nil
}
func (n *virtualNode) close() { n.stack.RemoveNIC(1); n.stack.Close(); n.link.Close() }
func fullAddress(a netip.AddrPort) tcpip.FullAddress { return tcpip.FullAddress{NIC:1,Addr:tcpip.AddrFromSlice(a.Addr().AsSlice()),Port:a.Port()} }
func (n *virtualNode) dial(ctx context.Context,a netip.AddrPort) (net.Conn,error) {
	if !a.Addr().Is4() || a.Port()==0 { return nil,fmt.Errorf("invalid virtual destination") }
	return gonet.DialContextTCP(ctx,n.stack,fullAddress(a),ipv4.ProtocolNumber)
}
func (n *virtualNode) listen(port uint16) (net.Listener,error) {
	return gonet.ListenTCP(n.stack,fullAddress(netip.AddrPortFrom(n.ip,port)),ipv4.ProtocolNumber)
}
func validIPv4(p []byte) bool {
	if len(p)<20 || len(p)>mtu || p[0]>>4!=4 { return false }
	h:=int(p[0]&15)*4
	if h<20 || h>len(p) || int(binary.BigEndian.Uint16(p[2:4]))!=len(p) || p[6]&0xbf!=0 || p[7]!=0 { return false }
	q:=p[h:]
	switch p[9] {
	case 6: return len(q)>=20 && int(q[12]>>4)*4>=20 && int(q[12]>>4)*4<=len(q)
	case 17: return len(q)>=8 && int(binary.BigEndian.Uint16(q[4:6]))==len(q)
	case 1: return len(q)>=8
	}
	return false
}
func (n *virtualNode) inject(p []byte) {
	if !validIPv4(p) {return}
	// The receive buffer can be reused only after the packet has its own bytes.
	pkt:=stack.NewPacketBuffer(stack.PacketBufferOptions{Payload:buffer.MakeWithData(append([]byte(nil),p...))})
	n.link.InjectInbound(header.IPv4ProtocolNumber,pkt)
	pkt.DecRef()
}

type packetWire struct {
	fd [2]int
	cancel context.CancelFunc
	wg sync.WaitGroup
	closeOnce sync.Once
	tx [2]atomic.Uint64
	rx [2]atomic.Uint64
	drops atomic.Uint64
}
func newWire(a,b *virtualNode) (*packetWire,error) {
	fds,err:=unix.Socketpair(unix.AF_UNIX,unix.SOCK_DGRAM|unix.SOCK_NONBLOCK|unix.SOCK_CLOEXEC,0)
	if err!=nil{return nil,err}
	for _, fd:=range fds {
		addr,e:=unix.Getsockname(fd)
		if _,ok:=addr.(*unix.SockaddrUnix); e!=nil || !ok {
			unix.Close(fds[0]); unix.Close(fds[1]); return nil,fmt.Errorf("non-private packet descriptor")
		}
	}
	ctx,cancel:=context.WithCancel(context.Background())
	w:=&packetWire{fd:fds,cancel:cancel}
	for i,n:=range []*virtualNode{a,b} {
		w.wg.Add(2)
		go w.out(ctx,i,n)
		go w.in(ctx,i,n)
	}
	return w,nil
}
// The Go pump has its own worker, not the native overlay event-loop
// thread. On a full datagram queue use a small bounded POLLOUT retry
// instead of immediately dropping a burst. Preserve packet order and
// cancel promptly; never grow an unbounded queue or block the router.
func sendVirtualPacket(ctx context.Context,fd int,data []byte) bool {
	deadline:=time.Now().Add(20*time.Millisecond)
	for attempts:=0;attempts<6 && ctx.Err()==nil;attempts++ {
		count,err:=unix.SendmsgN(fd,data,nil,nil,unix.MSG_DONTWAIT|unix.MSG_NOSIGNAL)
		if err==nil{return count==len(data)}
		if err!=unix.EAGAIN&&err!=unix.ENOBUFS&&err!=unix.EINTR{return false}
		if time.Now().After(deadline){return false}
		poll:=[]unix.PollFd{{Fd:int32(fd),Events:unix.POLLOUT}}
		if _,err=unix.Poll(poll,3);err!=nil&&err!=unix.EINTR{return false}
		if poll[0].Revents&(unix.POLLERR|unix.POLLHUP|unix.POLLNVAL)!=0{return false}
	}
	return false
}
func (w *packetWire) out(ctx context.Context,i int,n *virtualNode) {
	defer w.wg.Done()
	for {
		pkt:=n.link.ReadContext(ctx)
		if pkt==nil {return}
		view:=pkt.ToView()
		pkt.DecRef()
		data:=view.AsSlice()
		if validIPv4(data) {
			if sendVirtualPacket(ctx,w.fd[i],data) { w.tx[i].Add(1) } else { w.drops.Add(1) }
		} else {w.drops.Add(1)}
		view.Release()
	}
}
func (w *packetWire) in(ctx context.Context,i int,n *virtualNode) {
	defer w.wg.Done()
	buf:=make([]byte,mtu)
	for ctx.Err()==nil {
		poll:=[]unix.PollFd{{Fd:int32(w.fd[i]),Events:unix.POLLIN}}
		ready,err:=unix.Poll(poll,100)
		if err==unix.EINTR {continue}
		if err!=nil {return}
		if ready==0 {continue}
		if poll[0].Revents&unix.POLLIN==0 {return}
		count,_,flags,_,err:=unix.Recvmsg(w.fd[i],buf,nil,unix.MSG_DONTWAIT)
		if err==unix.EAGAIN || err==unix.EINTR {continue}
		if err!=nil {return}
		if flags&(unix.MSG_TRUNC|unix.MSG_CTRUNC)!=0 || !validIPv4(buf[:count]) {w.drops.Add(1);continue}
		w.rx[i].Add(1)
		n.inject(buf[:count])
	}
}
// Linux/Android identifies an unnamed AF_UNIX address by the returned
// sockaddr length (only sa_family_t). The x/sys string representation
// can conflate an unnamed address and an empty abstract namespace name.
// Inspect the kernel's raw length, not an ambiguous string.
// A connected datagram has to pass this check at BOTH endpoints.
func unnamedUnixAddress(fd int, op uintptr) bool {
	var addr unix.RawSockaddrUnix
	size:=uint32(unsafe.Sizeof(addr))
	_,_,errno:=unix.Syscall(op,uintptr(fd),uintptr(unsafe.Pointer(&addr)),uintptr(unsafe.Pointer(&size)))
	return errno==0 && addr.Family==unix.AF_UNIX && size==uint32(unsafe.Sizeof(addr.Family))
}

// Attach a descriptor handed off by the native packet platform. The
// duplicate is owned by Go; the caller retains ownership of its original.
// Validate on the duplicate before starting a pump; no host/IP socket.
func attachPrivateFD(n *virtualNode, fd int) (*packetWire,error) {
	if n==nil || fd<0 {return nil,fmt.Errorf("missing virtual node or packet descriptor")}
	owned,err:=unix.FcntlInt(uintptr(fd),unix.F_DUPFD_CLOEXEC,0)
	if err!=nil{return nil,err}
	ok:=false
	defer func(){if !ok{_ = unix.Close(owned)}}()
	kind,err:=unix.GetsockoptInt(owned,unix.SOL_SOCKET,unix.SO_TYPE)
	if err!=nil || kind!=unix.SOCK_DGRAM{return nil,fmt.Errorf("not a packet datagram descriptor")}
	if !unnamedUnixAddress(owned,unix.SYS_GETSOCKNAME) || !unnamedUnixAddress(owned,unix.SYS_GETPEERNAME) {
		return nil,fmt.Errorf("not an unnamed connected Unix socketpair")
	}
	flags,err:=unix.FcntlInt(uintptr(owned),unix.F_GETFL,0)
	if err!=nil || flags&unix.O_NONBLOCK==0{return nil,fmt.Errorf("blocking packet descriptor")}
	ctx,cancel:=context.WithCancel(context.Background())
	w:=&packetWire{fd:[2]int{owned,-1},cancel:cancel}
	ok=true
	w.wg.Add(2)
	go w.out(ctx,0,n)
	go w.in(ctx,0,n)
	return w,nil
}
func (w *packetWire) close() {
	w.closeOnce.Do(func(){
		w.cancel();w.wg.Wait()
		for _,fd:=range w.fd{if fd>=0{_ = unix.Close(fd)}}
	})
}
