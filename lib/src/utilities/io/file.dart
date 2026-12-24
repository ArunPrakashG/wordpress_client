// The `File` type used by `CreateMediaRequest.fromFile`.
//
// This is `dart:io`'s `File`. On the web (JavaScript and wasm) it is a
// stand-in that cannot be created, so nothing there imports `dart:io`.
//
// The real one has to be the default: the analyzer does not evaluate these
// conditions, and would otherwise reject every `File` an app passes in.
export 'file_io.dart'
    if (dart.library.js_interop) 'file_stub.dart'
    if (dart.library.html) 'file_stub.dart';
