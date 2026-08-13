#!/usr/bin/env dart
// SPDX-FileCopyrightText: 2026 Ines Mansouri and Nouha Mili
// SPDX-FileCopyrightText: 2026 Contributors to CoClinic
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Standalone LAN HTTP(S) server for the CoClinic admin panel.
///
/// This runs outside of Flutter so it works regardless of whether the
/// admin panel is launched via `flutter run -d chrome` (web) or
/// `flutter run -d windows` (desktop).
///
/// The scripts/ directory has its own minimal pubspec.yaml with zero
/// external dependencies, so when you run from inside scripts/ the
/// workspace's native-asset hooks (webcrypto, NASM, CMake, etc.) are
/// NOT triggered.  The script uses only dart:io, dart:async, dart:convert.
///
/// The server binds **both** HTTPS (port) and HTTP (port+1) so that:
///   - Native / mobile clients connect via HTTPS with self-signed cert
///     acceptance via badCertificateCallback.
///   - Web (browser) clients connect via plain HTTP because browsers
///     reject self-signed certificates from JavaScript.
///
/// The server also reverse-proxies the Matrix client API (`/_matrix/*`,
/// `/_synapse/*` and `/.well-known/matrix/client`) to a real homeserver,
/// so the same host:port serves both the clinic admin API and Matrix
/// chat.  Point it at the homeserver with `--matrix`
/// (default `http://localhost:8008`).
///
/// Usage:
///   cd scripts && dart run lan_server.dart                     # HTTPS 8080, HTTP 8081
///   cd scripts && dart run lan_server.dart --port 9090         # HTTPS 9090, HTTP 9091
///   cd scripts && dart run lan_server.dart --matrix http://127.0.0.1:8008
///
/// The server persists pending / approved / revoked status to a local
/// JSON file so state survives restarts.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ── Certificate management ──────────────────────────────────────────

/// Ensures a self-signed RSA certificate exists in [dir].
///
/// Tries (in order):
///   1. Use existing cert.pem + key.pem (setup-clinic.ps1 pre-generates these
///      via PowerShell/.NET crypto, no openssl required).
///   2. Run the companion PowerShell helper `scripts/generate-cert.ps1` when
///      running on Windows.
///   3. Fall back to `openssl req -x509 …` on non-Windows / if PowerShell fails.
///   4. Give a clear actionable error if nothing works.
Future<SecurityContext> _ensureCertificate(Directory dir) async {
  final certFile = File('${dir.path}/cert.pem');
  final keyFile = File('${dir.path}/key.pem');

  if (certFile.existsSync() && keyFile.existsSync()) {
    final ctx = SecurityContext()
      ..useCertificateChain(certFile.path)
      ..usePrivateKey(keyFile.path);
    return ctx;
  }

  final scriptPath = Platform.script.resolve('generate-cert.ps1').toFilePath();
  final certDns = Platform.environment['COCLINIC_CERT_DNS'] ?? 'clinic.local';
  final certO = Platform.environment['COCLINIC_CERT_ORG'] ?? 'CoClinic';
  final certC = Platform.environment['COCLINIC_CERT_COUNTRY'] ?? 'TN';

  Future<void> viaPowerShell() async {
    if (!Platform.isWindows) return;
    final ps = <String>['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass'];
    if (File(scriptPath).existsSync()) {
      ps.addAll(['-File', scriptPath, '-OutputDir', dir.path, '-DnsName', certDns]);
    } else {
      final inline = '''
        \$certDns = '$certDns';
        \$certO = '$certO';
        \$certC = '$certC';
        \$outDir = '${dir.path.replaceAll("'", "''")}';
        \$cert = New-SelfSignedCertificate -DnsName \$certDns, "localhost", "127.0.0.1", "matrix.\$certDns", "admin.\$certDns" -CertStoreLocation "Cert:\\CurrentUser\\My" -NotAfter (Get-Date).AddYears(10) -KeyExportPolicy Exportable -KeyUsage DigitalSignature, KeyEncipherment, DataEncipherment -Type SSLServerAuthentication -FriendlyName "CoClinic LAN";
        \$certBytes = \$cert.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx, "");
        \$tmpPfxCopy = Join-Path \$outDir "._tmp.pfx";
        [System.IO.File]::WriteAllBytes(\$tmpPfxCopy, \$certBytes);
        \$certPem = New-Object System.Text.StringBuilder;
        [void]\$certPem.AppendLine("-----BEGIN CERTIFICATE-----");
        \$raw = \$cert.RawData;
        [void]\$certPem.AppendLine([System.Convert]::ToBase64String(\$raw, [System.Base64FormattingOptions]::InsertLineBreaks));
        [void]\$certPem.AppendLine("-----END CERTIFICATE-----");
        Set-Content -Path (Join-Path \$outDir "cert.pem") -Value \$certPem.ToString() -Encoding ASCII -NoNewline;
        \$keyFlags = [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable -bor [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::PersistKeySet -bor [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::MachineKeySet;
        \$coll = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2Collection;
        \$coll.Import(\$tmpPfxCopy, "", \$keyFlags);
        \$cert2 = \$coll[0];
        \$rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey(\$cert2);
        \$keyPem = New-Object System.Text.StringBuilder;
        [void]\$keyPem.AppendLine("-----BEGIN PRIVATE KEY-----");
        [void]\$keyPem.AppendLine([System.Convert]::ToBase64String(\$rsa.ExportPkcs8PrivateKey(), [System.Base64FormattingOptions]::InsertLineBreaks));
        [void]\$keyPem.AppendLine("-----END PRIVATE KEY-----");
        Set-Content -Path (Join-Path \$outDir "key.pem") -Value \$keyPem.ToString() -Encoding ASCII -NoNewline;
        Remove-Item \$tmpPfxCopy -Force -ErrorAction SilentlyContinue;
      ''';
      ps.addAll(['-Command', inline]);
    }
    final result = await Process.run('powershell.exe', ps);
    if (result.exitCode != 0) {
      stderr.writeln('PowerShell cert gen failed: ${result.stderr}');
    }
  }

  Future<void> viaOpenSSL() async {
    final subj = '/CN=$certDns/O=$certO/C=$certC';
    final result = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048',
      '-keyout', keyFile.path, '-out', certFile.path,
      '-days', '3650', '-nodes', '-subj', subj,
      '-addext', 'subjectAltName=DNS:$certDns,DNS:localhost,DNS:matrix.$certDns,DNS:admin.$certDns,IP:127.0.0.1',
    ]);
    if (result.exitCode != 0) {
      stderr.writeln('openssl failed: ${result.stderr}');
    }
  }

  // Try strategies in order.
  final candidates = <Future<void> Function()>[
    if (Platform.isWindows) viaPowerShell,
    viaOpenSSL,
  ];
  var ok = false;
  for (final fn in candidates) {
    await fn();
    if (certFile.existsSync() && keyFile.existsSync()) {
      ok = true;
      break;
    }
  }

  if (!ok) {
    stderr.writeln('');
    stderr.writeln('ERROR: could not generate certificate for the LAN server.');
    stderr.writeln('');
    stderr.writeln('Options:');
    stderr.writeln('  A. Run setup-clinic.ps1 (it writes PEM certs to this folder).');
    stderr.writeln('  B. On Windows: ensure PowerShell execution policy allows scripts');
    stderr.writeln('     (Set-ExecutionPolicy RemoteSigned -Scope CurrentUser).');
    stderr.writeln('  C. On Linux/macOS: install openssl and put it on PATH.');
    stderr.writeln('  D. Manually write PEM files:');
    stderr.writeln('     cert.pem : ${certFile.path}');
    stderr.writeln('     key.pem  : ${keyFile.path}');
    exit(1);
  }

  print('Certificate: ${certFile.path}');
  final ctx = SecurityContext()
    ..useCertificateChain(certFile.path)
    ..usePrivateKey(keyFile.path);
  return ctx;
}

// ── Matrix reverse proxy ─────────────────────────────────────────────

/// Hop-by-hop headers that must never be forwarded between the client
/// and the upstream homeserver.
const _hopByHopHeaders = {
  'connection',
  'keep-alive',
  'transfer-encoding',
  'upgrade',
  'proxy-connection',
  'proxy-authenticate',
  'proxy-authorization',
  'te',
  'trailer',
  'accept-encoding',
  'content-encoding',
};

/// CORS headers are already added to every response by the handler, so
/// the upstream's copies are skipped to avoid duplicates.
const _corsHeaders = {
  'access-control-allow-origin',
  'access-control-allow-methods',
  'access-control-allow-headers',
  'access-control-expose-headers',
  'access-control-allow-credentials',
  'access-control-max-age',
};

bool _isLocalHost(String host) {
  return host == 'localhost' ||
      host == '127.0.0.1' ||
      host == '10.0.2.2' ||
      host.startsWith('192.168.') ||
      host.startsWith('10.') ||
      host.startsWith('172.');
}

/// Lazily-created HTTP client used to forward `/_matrix/*` requests to
/// the real homeserver.  Accepts self-signed certs for LAN hosts only
/// (same trust policy as the app's own LAN client).
HttpClient? _proxyClient;

HttpClient _proxyHttpClient() {
  final existing = _proxyClient;
  if (existing != null) return existing;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..badCertificateCallback = (cert, host, port) => _isLocalHost(host);
  _proxyClient = client;
  return client;
}

/// Forwards a Matrix request (`/_matrix/*`, `/_synapse/*` or
/// `/.well-known/matrix/client`) to the upstream homeserver.
///
/// `/_synapse/*` is forwarded so the admin panel can reach the Synapse
/// admin shared-secret registration endpoint (`/_synapse/admin/v1/register`)
/// through the same host:port as the rest of the Matrix API.
///
/// Returns `true` when the request was handled (success, failure, or the
/// upstream was unreachable — in which case a 502 is returned).
Future<bool> _proxyMatrix(HttpRequest request, Uri upstream) async {
  final path = request.uri.path;
  if (path != '/.well-known/matrix/client' &&
      !path.startsWith('/_matrix/') &&
      !path.startsWith('/_synapse/')) {
    return false;
  }

  final query = request.uri.hasQuery ? request.uri.query : '';
  final base = upstream.toString().replaceAll(RegExp(r'/$'), '');
  final target = Uri.parse('$base$path${query.isEmpty ? '' : '?$query'}');

  try {
    final client = _proxyHttpClient();
    final out = await client.openUrl(request.method, target);
    out.followRedirects = true;

    request.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == 'host' ||
          lower == 'content-length' ||
          _hopByHopHeaders.contains(lower)) {
        return;
      }
      out.headers.set(name, values);
    });

    final body = request.contentLength;
    if (body >= 0) out.contentLength = body;
    await out.addStream(request);
    final res = await out.close();
    final response = request.response;
    response.statusCode = res.statusCode;
    final upstreamLength = res.contentLength;
    if (upstreamLength >= 0) response.contentLength = upstreamLength;
    res.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == 'host' ||
          lower == 'content-length' ||
          _hopByHopHeaders.contains(lower) ||
          _corsHeaders.contains(lower)) {
        return;
      }
      response.headers.set(name, values);
    });
    await res.pipe(response);
    await response.close();
    return true;
  } catch (e, s) {
    stderr.writeln('[matrix proxy] $e\n$s');
    await _jsonResponse(request.response, 502, {
      'error': 'Matrix homeserver unreachable',
      'detail': e.toString(),
    });
    return true;
  }
}

// ── Data model ───────────────────────────────────────────────────────

class PendingUser {
  PendingUser({
    required this.userId,
    this.displayName = '',
    this.email = '',
    String? timestamp,
  }) : timestamp = timestamp ?? DateTime.now().toIso8601String();

  final String userId;
  final String displayName;
  final String email;
  final String timestamp;

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'displayName': displayName,
        'email': email,
        'timestamp': timestamp,
      };

  factory PendingUser.fromJson(Map<String, dynamic> j) => PendingUser(
        userId: j['userId'] as String? ?? '',
        displayName: j['displayName'] as String? ?? '',
        email: j['email'] as String? ?? '',
        timestamp: j['timestamp'] as String?,
      );
}

// ── Persistent store ─────────────────────────────────────────────────

class _Store {
  _Store(this._file);

  final File _file;
  List<PendingUser> pending = [];
  Map<String, String> statuses = {}; // userId → status name
  Map<String, String> emails = {}; // userId → email

  void load() {
    try {
      if (!_file.existsSync()) return;
      final json = jsonDecode(_file.readAsStringSync());
      pending = (json['pending'] as List? ?? [])
          .map((e) => PendingUser.fromJson(e as Map<String, dynamic>))
          .toList();
      statuses = Map<String, String>.from(json['statuses'] as Map? ?? {});
      emails = Map<String, String>.from(json['emails'] as Map? ?? {});
    } catch (_) {}
  }

  void save() {
    try {
      _file.writeAsStringSync(jsonEncode({
        'pending': pending.map((u) => u.toJson()).toList(),
        'statuses': statuses,
        'emails': emails,
      }));
    } catch (_) {}
  }

  void addPending(PendingUser user) {
    final idx = pending.indexWhere((u) => u.userId == user.userId);
    if (idx >= 0) {
      pending[idx] = user;
    } else {
      pending.add(user);
    }
    if (user.email.isNotEmpty) emails[user.userId] = user.email;
    statuses.putIfAbsent(user.userId, () => 'pending');
    save();
  }

  void removePending(String userId) {
    pending.removeWhere((u) => u.userId == userId);
    save();
  }

  void setStatus(String userId, String status) {
    statuses[userId] = status;
    if (status != 'pending') {
      pending.removeWhere((u) => u.userId == userId);
    }
    save();
  }

  String getStatus(String userId) => statuses[userId] ?? 'pending';
}

// ── HTTP server ──────────────────────────────────────────────────────

Future<void> main(List<String> args) async {
  var port = 8080;
  var upstream = Uri.parse(
    Platform.environment['COCLINIC_MATRIX_URL'] ?? 'http://localhost:8008',
  );
  for (var i = 0; i < args.length - 1; i++) {
    if (args[i] == '--port') port = int.tryParse(args[i + 1]) ?? port;
    if (args[i] == '--matrix') {
      final parsed = Uri.tryParse(args[i + 1]);
      if (parsed != null && parsed.host.isNotEmpty) upstream = parsed;
    }
  }
  final httpPort = port + 1;

  final dataDir = Platform.environment['APPDATA'] ??
      '${Platform.environment['HOME'] ?? '.'}/.coclinic';
  final dir = Directory(dataDir);
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final store = _Store(File('${dir.path}/lan_server.json'));
  store.load();

  final securityContext = await _ensureCertificate(dir);
  final ips = await _detectLanIps();
  final ip = ips.isNotEmpty ? ips.first : '0.0.0.0';

  // Shared request handler — used by both HTTPS and HTTP listeners.
  final handler = (HttpRequest request) =>
      _handleRequest(request, store, ip, port, upstream);

  // HTTPS listener (native / mobile clients).
  final httpsServer =
      await HttpServer.bindSecure(InternetAddress.anyIPv4, port, securityContext);
  httpsServer.listen(handler);

  // HTTP listener (web / browser clients — self-signed cert not accepted
  // by JavaScript fetch / XMLHttpRequest).
  final httpServer = await HttpServer.bind(InternetAddress.anyIPv4, httpPort);
  httpServer.listen(handler);

  print('┌──────────────────────────────────────────────┐');
  print('│  CoClinic LAN Server                         │');
  print('│  HTTPS  https://$ip:$port  (native)         │');
  print('│  HTTP   http://$ip:$httpPort   (web)         │');
  if (ips.length > 1) {
    print('│  Also on: ${ips.skip(1).join(', ')}');
  }
  print('│  Data: ${dir.path}');
  print('│  Press Ctrl+C to stop.                       │');
  print('└──────────────────────────────────────────────┘');

  // Handle graceful shutdown — close both servers.
  ProcessSignal.sigint.watch().listen((_) async {
    print('\nShutting down...');
    await httpsServer.close();
    await httpServer.close();
    exit(0);
  });
}

/// Routes a single HTTP request to the appropriate handler.
///
/// Shared by the HTTPS server (native clients) and HTTP server (web
/// clients) so both protocols support exactly the same endpoints.
Future<void> _handleRequest(
  HttpRequest request,
  _Store store,
  String ip,
  int port,
  Uri matrixUpstream,
) async {
  // CORS headers on every response.
  request.response.headers
    ..add('Access-Control-Allow-Origin', '*')
    ..add('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
    ..add('Access-Control-Allow-Headers', 'Content-Type, Authorization');

  if (request.method == 'OPTIONS') {
    request.response.statusCode = 204;
    await request.response.close();
    return;
  }

  try {
    final path = request.uri.path;

    // Matrix / Synapse API → reverse-proxied to the real homeserver.
    if (await _proxyMatrix(request, matrixUpstream)) return;

    // GET /health
    if (request.method == 'GET' && path == '/health') {
      await _jsonResponse(request.response, 200, {'status': 'ok'});
      return;
    }

    // POST /api/register
    if (request.method == 'POST' && path == '/api/register') {
      final body = await utf8.decoder.bind(request).join();
      final data = jsonDecode(body) as Map<String, dynamic>;
      final userId = data['userId'] as String?;
      if (userId == null || userId.isEmpty) {
        await _jsonResponse(request.response, 400, {'error': 'userId required'});
        return;
      }
      store.addPending(PendingUser(
        userId: userId,
        displayName: data['displayName'] as String? ?? '',
        email: data['email'] as String? ?? '',
      ));
      print('[register] $userId');
      await _jsonResponse(request.response, 200, {'status': 'ok', 'userId': userId});
      return;
    }

    // GET /api/pending
    if (request.method == 'GET' && path == '/api/pending') {
      await _jsonResponse(request.response, 200, {
        'pending': store.pending.map((u) => u.toJson()).toList(),
      });
      return;
    }

    // GET /api/status/{userId}
    if (request.method == 'GET' && path.startsWith('/api/status/')) {
      final userId = Uri.decodeComponent(path.substring('/api/status/'.length));
      await _jsonResponse(request.response, 200, {
        'status': store.getStatus(userId),
      });
      return;
    }

    // POST /api/approve/{userId}
    if (request.method == 'POST' && path.startsWith('/api/approve/')) {
      final userId = Uri.decodeComponent(path.substring('/api/approve/'.length));
      store.setStatus(userId, 'approved');
      print('[approve]  $userId');
      await _jsonResponse(request.response, 200, {'status': 'approved', 'userId': userId});
      return;
    }

    // POST /api/reject/{userId}
    if (request.method == 'POST' && path.startsWith('/api/reject/')) {
      final userId = Uri.decodeComponent(path.substring('/api/reject/'.length));
      store.setStatus(userId, 'revoked');
      print('[reject]   $userId');
      await _jsonResponse(request.response, 200, {'status': 'revoked', 'userId': userId});
      return;
    }

    // GET /api/server-info
    if (request.method == 'GET' && path == '/api/server-info') {
      await _jsonResponse(request.response, 200, {
        'ip': ip,
        'port': port,
        'lanApiBase': 'https://$ip:$port',
      });
      return;
    }

    await _jsonResponse(request.response, 404, {'error': 'not found'});
  } catch (e, s) {
    stderr.writeln('[error] $e\n$s');
    await _jsonResponse(request.response, 500, {'error': 'internal'});
  }
}

Future<void> _jsonResponse(HttpResponse res, int status, Object body) async {
  res.statusCode = status;
  res.headers.contentType = ContentType.json;
  res.write(jsonEncode(body));
  await res.close();
}

/// Detects LAN IPs and returns them ranked best-first.
///
/// Priority:
///   1. RFC 1918 on common LAN subnets (192.168.0–3.x, 10.x.x.x)
///   2. Other RFC 1918 addresses (172.16–31.x.x)
///   3. Everything else
///
/// Known virtual-adapter subnets (VMware 192.168.190.x, VirtualBox
/// 192.168.56.x, Docker 172.17.x.x) are deprioritized.
Future<List<String>> _detectLanIps() async {
  final candidates = <_IpCandidate>[];
  try {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLinkLocal: false,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        if (addr.address.startsWith('169.254.')) continue;
        candidates.add(_IpCandidate(addr.address, iface.name));
      }
    }
  } catch (_) {}

  candidates.sort((a, b) => b.score.compareTo(a.score));
  return candidates.map((c) => c.address).toList();
}

class _IpCandidate {
  _IpCandidate(this.address, this.ifaceName);

  final String address;
  final String ifaceName;

  /// Higher is better.
  int get score {
    // Deprioritise well-known virtual-adapter ranges.
    if (address.startsWith('192.168.190.')) return -30; // VMware
    if (address.startsWith('192.168.56.')) return -30; // VirtualBox
    if (address.startsWith('172.17.')) return -30; // Docker default
    if (address.startsWith('172.18.')) return -29; // Docker user-net
    if (ifaceName.toLowerCase().contains('vmware') ||
        ifaceName.toLowerCase().contains('virtualbox') ||
        ifaceName.toLowerCase().contains('vethernet') ||
        ifaceName.toLowerCase().contains('hyper-v')) {
      return -20;
    }

    // Prefer common LAN subnets.
    if (address.startsWith('192.168.1.')) return 100;
    if (address.startsWith('192.168.0.')) return 95;
    if (address.startsWith('192.168.2.')) return 90;
    if (address.startsWith('192.168.3.')) return 85;
    if (address.startsWith('192.168.')) return 70;
    if (address.startsWith('10.')) return 60;

    // Other RFC 1918.
    if (address.startsWith('172.')) {
      final second = int.tryParse(address.split('.').elementAtOrNull(1) ?? '');
      if (second != null && second >= 16 && second <= 31) return 40;
    }

    return 0;
  }
}
