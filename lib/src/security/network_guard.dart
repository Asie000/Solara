import 'dart:io';
import 'dart:typed_data';

/// SSRF protection helpers for plugin HTTP and credential-bearing tools.
class NetworkGuard {
  const NetworkGuard._();

  /// Whether an IP address is loopback, private, link-local, CGNAT, reserved,
  /// or otherwise local/special-purpose rather than public internet.
  static bool isPrivateOrLocalAddress(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
      return true;
    }
    final raw = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return _isPrivateIpv4(raw);
    }
    if (raw.length == 16) {
      // Unspecified ::
      if (raw.every((byte) => byte == 0)) {
        return true;
      }
      // Unique local fc00::/7
      if (raw[0] == 0xfc || raw[0] == 0xfd) {
        return true;
      }
      // IPv4-mapped ::ffff:a.b.c.d
      if (raw.sublist(0, 10).every((byte) => byte == 0) &&
          raw[10] == 0xff &&
          raw[11] == 0xff) {
        return _isPrivateIpv4(raw.sublist(12));
      }
    }
    return false;
  }

  static bool _isPrivateIpv4(List<int> bytes) {
    if (bytes.length < 4) {
      return true;
    }
    final a = bytes[0];
    final b = bytes[1];
    final c = bytes[2];
    if (a == 0 || a == 10 || a == 127 || a >= 224) {
      return true;
    }
    if (a == 100 && b >= 64 && b <= 127) {
      return true; // CGNAT 100.64.0.0/10
    }
    if (a == 169 && b == 254) {
      return true; // Link-local / cloud metadata
    }
    if (a == 172 && b >= 16 && b <= 31) {
      return true;
    }
    if (a == 192 && ((b == 168) || (b == 0 && (c == 0 || c == 2)))) {
      return true;
    }
    if (a == 192 && b == 88 && c == 99) {
      return true;
    }
    if (a == 198 && (b == 18 || b == 19)) {
      return true; // Benchmarking range
    }
    return false;
  }

  static bool isLocalHostName(String host) {
    final normalized = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
    if (normalized.isEmpty ||
        normalized == 'localhost' ||
        normalized.endsWith('.localhost') ||
        normalized.endsWith('.local') ||
        normalized.endsWith('.internal') ||
        normalized.endsWith('.lan') ||
        normalized.endsWith('.home') ||
        normalized.endsWith('.arpa')) {
      return true;
    }
    final literal = _parseIpLiteral(normalized);
    return literal != null && isPrivateOrLocalAddress(literal);
  }

  /// Parses dotted-quad, single-integer decimal, hex, and octal IPv4 forms.
  static InternetAddress? _parseIpLiteral(String host) {
    final direct = InternetAddress.tryParse(host);
    if (direct != null) {
      return direct;
    }
    // Catch legacy numeric IPv4 forms like 2130706433 or 0x7f000001.
    if (!RegExp(r'^(0x[0-9a-fA-F]+|[0-9]+)(\.(0x[0-9a-fA-F]+|[0-9]+))*$')
        .hasMatch(host)) {
      return null;
    }
    final parts = host.split('.');
    final values = <int>[];
    for (final part in parts) {
      int? value;
      if (part.startsWith('0x') || part.startsWith('0X')) {
        value = int.tryParse(part.substring(2), radix: 16);
      } else if (part.length > 1 && part.startsWith('0')) {
        value = int.tryParse(part.substring(1), radix: 8);
      } else {
        value = int.tryParse(part);
      }
      if (value == null || value < 0) {
        return null;
      }
      values.add(value);
    }
    int numeric;
    if (values.length == 1) {
      numeric = values[0];
    } else if (values.length <= 4) {
      if (values.sublist(0, values.length - 1).any((v) => v > 255)) {
        return null;
      }
      numeric = values[values.length - 1];
      for (var i = 0; i < values.length - 1; i++) {
        numeric |= values[i] << (8 * (3 - i));
      }
    } else {
      return null;
    }
    if (numeric < 0 || numeric > 0xffffffff) {
      return null;
    }
    return InternetAddress.fromRawAddress(
      Uint8List.fromList([
        (numeric >> 24) & 0xff,
        (numeric >> 16) & 0xff,
        (numeric >> 8) & 0xff,
        numeric & 0xff,
      ]),
    );
  }

  /// Ensures [uri] is a public http/https URL with a public resolved address.
  static Future<void> assertPublicHttpUri(Uri uri) async {
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw const SocketException('Only http/https URLs with a host are allowed.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw const SocketException('Credentials in URLs are not allowed.');
    }
    if (isLocalHostName(uri.host)) {
      throw const SocketException('Loopback or private addresses are not allowed.');
    }
    final literal = InternetAddress.tryParse(uri.host);
    final addresses = literal != null
        ? [literal]
        : await InternetAddress.lookup(uri.host);
    if (addresses.isEmpty) {
      throw const SocketException('Host did not resolve to any address.');
    }
    for (final address in addresses) {
      if (isPrivateOrLocalAddress(address)) {
        throw const SocketException(
          'Host resolves to a private or local network address.',
        );
      }
    }
  }

  static bool isLoopbackWebOrigin(String? origin) {
    if (origin == null || origin.isEmpty) {
      return false;
    }
    final uri = Uri.tryParse(origin);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  static bool isLoopbackProxyHostHeader(String? hostHeader) {
    if (hostHeader == null || hostHeader.isEmpty) {
      return false;
    }
    final uri = Uri.tryParse('http://$hostHeader');
    if (uri == null) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }
}
