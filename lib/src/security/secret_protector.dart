import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const String _secretPrefix = 'dpapi:';

/// Encrypts secrets at rest using Windows DPAPI (per-user scope).
///
/// Values produced by [protectSecret] carry a `dpapi:` prefix. Legacy plaintext
/// values are returned unchanged by [unprotectSecret], allowing transparent
/// migration on next write. On non-Windows platforms DPAPI is unavailable and
/// values are stored as-is.
String protectSecret(String value) {
  if (value.isEmpty) {
    return '';
  }
  if (value.startsWith(_secretPrefix)) {
    return value;
  }
  if (!Platform.isWindows) {
    return value;
  }
  final encrypted = _Dpapi.protect(utf8.encode(value));
  if (encrypted == null) {
    return value;
  }
  return '$_secretPrefix${base64Encode(encrypted)}';
}

/// Reverses [protectSecret]. Returns an empty string if a `dpapi:` blob cannot
/// be decrypted (for example, after a cross-machine database sync).
String unprotectSecret(String stored) {
  if (!stored.startsWith(_secretPrefix)) {
    return stored;
  }
  if (!Platform.isWindows) {
    return '';
  }
  try {
    final raw = base64Decode(stored.substring(_secretPrefix.length));
    final decrypted = _Dpapi.unprotect(raw);
    return decrypted == null ? '' : utf8.decode(decrypted);
  } catch (_) {
    return '';
  }
}

base class _CryptBlob extends Struct {
  @Uint32()
  external int cbData;

  external Pointer<Uint8> pbData;
}

typedef _CryptNative = Int32 Function(
  Pointer<_CryptBlob>,
  Pointer<Utf16>,
  Pointer<_CryptBlob>,
  Pointer<Void>,
  Pointer<Void>,
  Uint32,
  Pointer<_CryptBlob>,
);
typedef _CryptDart = int Function(
  Pointer<_CryptBlob>,
  Pointer<Utf16>,
  Pointer<_CryptBlob>,
  Pointer<Void>,
  Pointer<Void>,
  int,
  Pointer<_CryptBlob>,
);

typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void>);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void>);

class _Dpapi {
  static const int _uiForbidden = 0x1;
  static final DynamicLibrary _crypt32 = DynamicLibrary.open('crypt32.dll');
  static final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');
  static final _CryptDart _protectFn = _crypt32
      .lookupFunction<_CryptNative, _CryptDart>('CryptProtectData');
  static final _CryptDart _unprotectFn = _crypt32
      .lookupFunction<_CryptNative, _CryptDart>('CryptUnprotectData');
  static final _LocalFreeDart _localFree = _kernel32
      .lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');
  static final Uint8List _entropy = Uint8List.fromList(
    utf8.encode('Solara.Credentials.v1'),
  );

  static List<int>? protect(List<int> input) =>
      _transform(input, isProtect: true);

  static List<int>? unprotect(List<int> input) =>
      _transform(input, isProtect: false);

  static List<int>? _transform(List<int> input, {required bool isProtect}) {
    final inputBlob = calloc<_CryptBlob>();
    final entropyBlob = calloc<_CryptBlob>();
    final outBlob = calloc<_CryptBlob>();
    final size = input.isEmpty ? 1 : input.length;
    final inputBytes = calloc<Uint8>(size);
    final entropyBytes = calloc<Uint8>(_entropy.length);
    try {
      inputBytes.asTypedList(size).setAll(0, input);
      inputBlob.ref.cbData = input.length;
      inputBlob.ref.pbData = inputBytes;

      entropyBytes.asTypedList(_entropy.length).setAll(0, _entropy);
      entropyBlob.ref.cbData = _entropy.length;
      entropyBlob.ref.pbData = entropyBytes;

      final fn = isProtect ? _protectFn : _unprotectFn;
      final ok = fn(
        inputBlob,
        nullptr,
        entropyBlob,
        nullptr,
        nullptr,
        _uiForbidden,
        outBlob,
      );
      if (ok == 0 || outBlob.ref.cbData == 0) {
        if (outBlob.ref.pbData != nullptr) {
          _localFree(outBlob.ref.pbData.cast());
        }
        return null;
      }
      final result = Uint8List.fromList(
        outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
      );
      _localFree(outBlob.ref.pbData.cast());
      outBlob.ref.pbData = nullptr;
      return result;
    } catch (_) {
      if (outBlob.ref.pbData != nullptr) {
        _localFree(outBlob.ref.pbData.cast());
      }
      return null;
    } finally {
      calloc.free(outBlob);
      calloc.free(inputBlob);
      calloc.free(entropyBlob);
      calloc.free(inputBytes);
      calloc.free(entropyBytes);
    }
  }
}
