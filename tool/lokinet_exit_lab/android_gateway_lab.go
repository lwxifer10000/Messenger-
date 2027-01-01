//go:build android && cgo

// Experimental native ABI: one generation, bounded configuration, explicit
// private descriptor, per-generation credential, stale close rejection.
// No callback can publish 'ready' from only a listener or this handle.
package main

/*
#include <stdint.h>
*/
import "C"

import(
	"context"
	"sync"
	"unsafe"
)

var gatewayLab struct{
	sync.Mutex
	generation uint64
	active *gatewaySession
}

//export MessengerNetstackGatewayOpen
func MessengerNetstackGatewayOpen(fd C.int,config *C.char,length C.int,output *C.char,capacity C.int) C.uint64_t{
	if fd<0||config==nil||length<1||length>maxGatewayConfig||output==nil||capacity<128||capacity>4096{return 0}
	buffer:=unsafe.Slice((*byte)(unsafe.Pointer(output)),int(capacity));clear(buffer)
	gatewayLab.Lock();defer gatewayLab.Unlock()
	if gatewayLab.active!=nil||gatewayLab.generation==^uint64(0){return 0}
	data:=C.GoBytes(unsafe.Pointer(config),length)
	g,e:=openGatewaySession(context.Background(),int(fd),data);if e!=nil{return 0}
	address:=g.proxy.address()
	if len(address)>=len(buffer){g.close();return 0}
	copy(buffer,address)
	gatewayLab.generation++;gatewayLab.active=g
	return C.uint64_t(gatewayLab.generation)
}

//export MessengerNetstackGatewayClose
func MessengerNetstackGatewayClose(generation C.uint64_t) C.int{
	gatewayLab.Lock();defer gatewayLab.Unlock()
	if gatewayLab.active==nil||generation==0||uint64(generation)!=gatewayLab.generation{return 1}
	gatewayLab.active.close();gatewayLab.active=nil
	return 0
}
