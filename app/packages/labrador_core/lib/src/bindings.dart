// Raw FFI bindings to labrador-core's C ABI (core/ffi/main.go). The library
// is built and bundled by hook/build.dart under this file's asset id.
@DefaultAsset('package:labrador_core/src/bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

@Native<Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)>(
  symbol: 'LabradorCall',
)
external Pointer<Utf8> labradorCall(Pointer<Utf8> method, Pointer<Utf8> args);

@Native<Void Function(Pointer<Utf8>)>(symbol: 'LabradorFree')
external void labradorFree(Pointer<Utf8> p);
