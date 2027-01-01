//go:build android && cgo

// Disposable offline Android interoperability test. No production proxy,
// context, user data or external network access is enabled by this export.
package main

/*
#include <stdint.h>
*/
import "C"

import (
	"bytes"
	"context"
	"io"
	"net/netip"
	"time"
)

//export MessengerNetstackLabRoundtrip
func MessengerNetstackLabRoundtrip(fdA, fdB C.int) C.int {
	a,e:=newNode(clientIP);if e!=nil{return 1};defer a.close()
	b,e:=newNode(relayIP);if e!=nil{return 2};defer b.close()
	wa,e:=attachPrivateFD(a,int(fdA));if e!=nil{return 3};defer wa.close()
	wb,e:=attachPrivateFD(b,int(fdB));if e!=nil{return 4};defer wb.close()
	l,e:=b.listen(5233);if e!=nil{return 5};defer l.Close()
	// More than 64 KiB, traversing the actual native packet platform
	// adapter for every emitted TCP segment in both directions.
	payload:=bytes.Repeat([]byte("Android-native-Lokinet-XFTP!"),4096)
	done:=make(chan error,1)
	go func(){
		c,e:=l.Accept();if e!=nil{done<-e;return};defer c.Close()
		_ = c.SetDeadline(time.Now().Add(10*time.Second))
		p:=make([]byte,len(payload));_,e=io.ReadFull(c,p)
		if e==nil{e=writeAll(c,p)};done<-e
	}()
	ctx,cancel:=context.WithTimeout(context.Background(),8*time.Second);defer cancel()
	c,e:=a.dial(ctx,netip.AddrPortFrom(relayIP,5233));if e!=nil{return 6};defer c.Close()
	_ = c.SetDeadline(time.Now().Add(10*time.Second))
	if e=writeAll(c,payload);e!=nil{return 7}
	returned:=make([]byte,len(payload));if _,e=io.ReadFull(c,returned);e!=nil{return 8}
	if !bytes.Equal(returned,payload){return 9}
	select{case e=<-done:if e!=nil{return 10};case <-time.After(2*time.Second):return 11}
	if wa.tx[0].Load()==0||wa.rx[0].Load()==0||wb.tx[0].Load()==0||wb.rx[0].Load()==0{return 12}
	return 0
}
