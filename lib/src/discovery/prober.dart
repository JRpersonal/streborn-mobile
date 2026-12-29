import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'address.dart';
import 'agent_info.dart';
import 'stereo_pair.dart';
import 'stock.dart';

/// An STR agent that answered at [host]:[port].
class AgentHit {
  const AgentHit(this.host, this.port, this.info);
  final String host;
  final int port;
  final AgentInfo info;
}

/// One entry of an agent's `GET /api/peers` answer
/// (`webui.PeerLink` in the main repo: name, url, deviceID, ip, reachable).
class PeerLink {
  const PeerLink({
    required this.host,
    this.port,
    this.name = '',
    this.deviceId = '',
    this.reachable = true,
  });
  final String host;
  final int? port;
  final String name;
  final String deviceId;
  final bool reachable;

  /// Parses the peer list body. Entries without a usable address are
  /// dropped; anything that is not a JSON list yields an empty list.
  static List<PeerLink> parseList(String body) {
    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    final out = <PeerLink>[];
    for (final e in decoded) {
      if (e is! Map) continue;
      final url = e['url'] is String ? Uri.tryParse(e['url'] as String) : null;
      var host = e['ip'] is String ? (e['ip'] as String).trim() : '';
      if (host.isEmpty && url != null) host = url.host;
      if (host.isEmpty) continue;
      final parsed = parseManualAddress(host);
      if (parsed == null || parsed.port != null) continue;
      final port = (url != null && url.hasPort) ? url.port : null;
      out.add(PeerLink(
        host: parsed.host,
        port: port,
        name: e['name'] is String ? (e['name'] as String).trim() : '',
        deviceId: e['deviceID'] is String
            ? normalizeDeviceId(e['deviceID'] as String)
            : '',
        reachable: e['reachable'] != false,
      ));
    }
    return out;
  }
}

/// Talks to agents. Every request is a single short GET with a hard timeout;
/// nothing here repeats on its own.
class Prober {
  Prober({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Default per-request timeout for the subnet sweep.
  static const scanTimeout = Duration(milliseconds: 800);

  /// A more patient timeout for a single known address. A speaker in Wi-Fi
  /// power save can take over a second to move its first packet.
  static const verifyTimeout = Duration(milliseconds: 1500);

  /// The second question to a speaker that is known to be there but whose
  /// agent said nothing within [verifyTimeout], before the app calls it a
  /// speaker without STR.
  static const patientTimeout = Duration(seconds: 6);

  /// Asks [host] on [port] whether it is an STR agent.
  Future<AgentHit?> probePort(String host, int port,
      {Duration timeout = scanTimeout}) async {
    final body = await _get(
        Uri(scheme: 'http', host: host, port: port, path: '/api/agent/version'),
        timeout);
    if (body == null) return null;
    final info = AgentInfo.parse(body);
    return info == null ? null : AgentHit(host, port, info);
  }

  /// Tries [preferredPort] first, then 8888 and 17008 (see [strPorts]), and
  /// returns the first port that answers as an STR agent.
  Future<AgentHit?> probe(String host,
      {int? preferredPort, Duration timeout = scanTimeout}) async {
    for (final port in portsToTry(preferredPort)) {
      final hit = await probePort(host, port, timeout: timeout);
      if (hit != null) return hit;
    }
    return null;
  }

  /// Fetches the speakers [host]:[port] knows about.
  Future<List<PeerLink>> peers(String host, int port,
      {Duration timeout = const Duration(seconds: 2)}) async {
    final body = await _get(
        Uri(scheme: 'http', host: host, port: port, path: '/api/peers'), timeout);
    return body == null ? const [] : PeerLink.parseList(body);
  }

  /// Asks the agent whether its speaker is half of a stereo pair. [answered]
  /// is false when it did not say, so an old answer can stand.
  Future<({bool answered, StereoPair? pair})> stereoPair(String host, int port,
      {Duration timeout = const Duration(seconds: 5)}) async {
    final body = await _get(
        Uri(scheme: 'http', host: host, port: port, path: '/api/box/zone'),
        timeout);
    return (
      answered: body != null,
      pair: body == null ? null : StereoPair.parseZone(body)
    );
  }

  /// Asks [host] for the speaker firmware's own `GET :8090/info`. Returns
  /// what it says when the answer is a SoundTouch `<info>` document, else
  /// null. This does not tell STR and stock apart; the caller checks for an
  /// agent separately.
  Future<StockInfo?> stockInfo(String host,
      {Duration timeout = scanTimeout}) async {
    final body = await _get(
        Uri(scheme: 'http', host: host, port: stockPort, path: '/info'),
        timeout,
        accept: 'application/xml, text/xml, */*');
    return body == null ? null : StockInfo.parse(body);
  }

  /// One GET with a hard deadline. The deadline aborts the request itself,
  /// not just the wait for it, so a sweep of a few hundred silent addresses
  /// does not leave a few hundred half-open connections behind.
  Future<String?> _get(Uri url, Duration timeout,
      {String accept = 'application/json'}) async {
    final abort = Completer<void>();
    final timer = Timer(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final req = http.AbortableRequest('GET', url, abortTrigger: abort.future)
        ..followRedirects = false
        ..headers['Accept'] = accept;
      final resp = await _client.send(req).timeout(timeout);
      if (resp.statusCode != 200) {
        unawaited(resp.stream.drain<void>().catchError((_) {}));
        return null;
      }
      return await _readCapped(resp.stream).timeout(timeout);
    } catch (_) {
      // Timeouts, refused connections, resets, aborts, bad responses: all
      // mean "not an agent here right now".
      return null;
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  /// The body as text, or null once it grows past [AgentInfo.maxBodyBytes].
  static Future<String?> _readCapped(Stream<List<int>> stream) async {
    final bytes = <int>[];
    await for (final chunk in stream) {
      bytes.addAll(chunk);
      if (bytes.length > AgentInfo.maxBodyBytes) return null;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  void close() => _client.close();
}

/// Runs [task] over [items] with at most [concurrency] in flight. Stops
/// starting new tasks once [cancelled] returns true.
Future<void> runBounded<T>(
  Iterable<T> items,
  int concurrency,
  Future<void> Function(T item) task, {
  bool Function()? cancelled,
}) async {
  final it = items.iterator;
  Future<void> worker() async {
    while (true) {
      if (cancelled?.call() ?? false) return;
      if (!it.moveNext()) return;
      final item = it.current;
      try {
        await task(item);
      } catch (_) {
        // A failing task must not take the other workers down.
      }
    }
  }

  await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
}
