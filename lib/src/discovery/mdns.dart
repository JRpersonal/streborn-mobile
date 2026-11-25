import 'dart:async';
import 'dart:io';

import 'package:nsd/nsd.dart' as nsd;

import 'agent_info.dart';

/// The DNS-SD service types an STR agent announces
/// (discovery/discovery.go in the main repo). New agents announce both;
/// agents from before the rename only the legacy one.
const strServiceType = '_streborn._tcp';
const legacyStrServiceType = '_soundtouchstick._tcp';
const strServiceTypes = [strServiceType, legacyStrServiceType];

/// One resolved mDNS service.
class MdnsSighting {
  const MdnsSighting({
    required this.serviceType,
    required this.instanceName,
    required this.addresses,
    this.hostName,
    this.port,
    this.txt = TxtRecord.empty,
  });

  final String serviceType;
  final String instanceName;

  /// IPv4 addresses the service resolved to. Probed first.
  final List<String> addresses;

  /// The announced host name, tried when no address resolved.
  final String? hostName;

  /// The announced port. A hint only: BCO chassis announce 8888 but are
  /// reachable from the LAN on 17008, so the probe tries both anyway.
  final int? port;
  final TxtRecord txt;
}

/// Browses for STR services. Separate from the nsd plugin so discovery can be
/// tested without a network.
abstract class MdnsBrowser {
  /// Starts browsing [serviceTypes]; sightings arrive on [sightings] until
  /// [stop] is called.
  Future<void> start(List<String> serviceTypes);

  Stream<MdnsSighting> get sightings;

  /// Stops every running browse. Safe to call when nothing runs.
  Future<void> stop();
}

/// [MdnsBrowser] backed by the `nsd` plugin: NsdManager on Android,
/// NetServiceBrowser on iOS. On Android the plugin holds a Wi-Fi multicast
/// lock exactly between start and stop.
class NsdMdnsBrowser implements MdnsBrowser {
  final _controller = StreamController<MdnsSighting>.broadcast();
  final List<nsd.Discovery> _running = [];

  @override
  Stream<MdnsSighting> get sightings => _controller.stream;

  @override
  Future<void> start(List<String> serviceTypes) async {
    await stop();
    for (final type in serviceTypes) {
      try {
        final d = await nsd.startDiscovery(type,
            ipLookupType: nsd.IpLookupType.v4);
        d.addServiceListener((service, status) {
          if (status != nsd.ServiceStatus.found) return;
          final s = _toSighting(type, service);
          if (s != null && !_controller.isClosed) _controller.add(s);
        });
        _running.add(d);
      } catch (_) {
        // One service type failing (no Wi-Fi, permission denied on iOS) must
        // not keep the other one or the other mechanisms from running.
      }
    }
  }

  @override
  Future<void> stop() async {
    final running = List.of(_running);
    _running.clear();
    for (final d in running) {
      try {
        await nsd.stopDiscovery(d);
      } catch (_) {}
    }
  }

  static MdnsSighting? _toSighting(String type, nsd.Service s) {
    final addrs = <String>[
      for (final a in s.addresses ?? const <InternetAddress>[])
        if (a.type == InternetAddressType.IPv4) a.address,
    ];
    final host = s.host;
    if (addrs.isEmpty && (host == null || host.isEmpty)) return null;
    return MdnsSighting(
      serviceType: type,
      instanceName: s.name ?? '',
      addresses: addrs,
      hostName: host,
      port: s.port,
      txt: TxtRecord.parse(s.txt),
    );
  }
}
