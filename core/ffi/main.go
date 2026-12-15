// Command ffi builds labrador-core as a C library for the Flutter app:
// c-shared on Android, Windows, macOS and Linux, c-archive on iOS.
//
// The ABI is two functions. LabradorCall takes a method name and a JSON
// argument object and returns a JSON envelope {"ok":true,"result":…} or
// {"ok":false,"error":"…"}; the caller frees the result with LabradorFree.
// Calls are synchronous; the app runs slow ones (probe) on a background
// isolate. See core/README.md for the method list.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"unsafe"

	"github.com/soloa715/labrador/core/engine"
)

var eng = engine.New()

//export LabradorCall
func LabradorCall(method *C.char, args *C.char) *C.char {
	var a []byte
	if args != nil {
		a = []byte(C.GoString(args))
	}
	out := engine.Dispatch(eng, C.GoString(method), a)
	return C.CString(string(out))
}

//export LabradorFree
func LabradorFree(p *C.char) {
	C.free(unsafe.Pointer(p))
}

func main() {}
