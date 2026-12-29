import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streborn_mobile/src/discovery/mdns.dart';

/// Placeholder ids. Never real device ids.
const idA = 'AABBCCDDEE01';
const idB = 'AABBCCDDEE02';
const idC = 'AABBCCDDEE03';

/// A version answer shaped like a real agent's (all values strings, the
/// usual status flags present).
Map<String, String> agentVersion({
  String version = 'v1.9.2',
  String? name,
  String? model = 'SoundTouch 10',
  String? deviceId,
  String? boxDeviceId,
}) =>
    {
      'version': version,
      'build': '2026-11-25-0930',
      'friendlyName': ?name,
      if (name != null && model != null) 'model': model,
      'goLibrespot': 'present',
      'presetRows': '2',
      'usbStick': 'absent',
      'boxHealth': 'ok',
      'internet': 'ok',
      'deviceID': ?deviceId,
      'boxDeviceID': ?boxDeviceId,
    };

/// A pretend local network. Routes are keyed by "host:port"; everything not
/// routed behaves like a dead address (connection refused).
class FakeLan {
  final Map<String, Map<String, String>> agents = {};
  final Map<String, List<Object?>> peers = {};
  final Map<String, String> rawVersionBodies = {};

  /// Answers of `GET /api/box/zone`, keyed by "host:port".
  final Map<String, Object?> zones = {};

  /// Bodies of the speaker firmware's own `GET :8090/info`, keyed by host.
  final Map<String, String> stockInfo = {};
  final List<String> requests = [];

  /// How long the agent on "host:port" takes to answer.
  final Map<String, Duration> slow = {};

  void agent(String hostPort, Map<String, String> version,
      {List<Object?>? peerList}) {
    agents[hostPort] = version;
    if (peerList != null) peers[hostPort] = peerList;
  }

  /// Something that answers on the port but is not an STR agent.
  void foreign(String hostPort, String body) => rawVersionBodies[hostPort] = body;

  /// A speaker whose firmware answers `:8090/info` (every SoundTouch speaker
  /// does, with or without STR).
  void stock(String host, {String name = '', String type = 'SoundTouch 10', String deviceId = ''}) =>
      stockInfo[host] = '<?xml version="1.0" encoding="UTF-8" ?>'
          '<info deviceID="$deviceId"><name>$name</name><type>$type</type>'
          '<margeAccountUUID></margeAccountUUID></info>';

  bool asked(String host) => requests.any((r) => r.startsWith('$host:'));

  http.Client client() => MockClient((req) async {
        final key = '${req.url.host}:${req.url.port}';
        requests.add('$key${req.url.path}');
        if (req.url.path == '/api/agent/version') {
          if (agents.containsKey(key)) {
            if (slow[key] case final d?) await Future<void>.delayed(d);
            return http.Response(jsonEncode(agents[key]), 200,
                headers: {'content-type': 'application/json'});
          }
          if (rawVersionBodies.containsKey(key)) {
            return http.Response(rawVersionBodies[key]!, 200);
          }
        }
        if (req.url.path == '/info' &&
            req.url.port == 8090 &&
            stockInfo.containsKey(req.url.host)) {
          return http.Response(stockInfo[req.url.host]!, 200,
              headers: {'content-type': 'text/xml; charset=utf-8'});
        }
        if (req.url.path == '/api/peers' && agents.containsKey(key)) {
          return http.Response(jsonEncode(peers[key] ?? const []), 200);
        }
        if (req.url.path == '/api/box/zone' && zones.containsKey(key)) {
          return http.Response(jsonEncode(zones[key]), 200);
        }
        throw http.ClientException('connection refused', req.url);
      });
}

class FakeMdnsBrowser implements MdnsBrowser {
  final _ctrl = StreamController<MdnsSighting>.broadcast();
  int starts = 0;
  int stops = 0;
  List<String> lastTypes = const [];

  @override
  Stream<MdnsSighting> get sightings => _ctrl.stream;

  @override
  Future<void> start(List<String> serviceTypes) async {
    starts++;
    lastTypes = serviceTypes;
  }

  @override
  Future<void> stop() async => stops++;

  void emit(MdnsSighting s) => _ctrl.add(s);
}
