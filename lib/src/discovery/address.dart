/// Address helpers: the two STR ports, manual-entry parsing, the /24 sweep
/// list, and "is this a LAN address" checks.
library;

/// The ports an STR agent answers on, in probe order.
///
/// sm2 chassis (SoundTouch 10, most 20/30) serve the agent directly on 8888.
/// BCO / whitelisted chassis (Portable, the other 20/30 variants, Wave) only
/// let 17008 in from the LAN, where a PREROUTING redirect hands it to the
/// agent. A probe on the wrong port looks exactly like a dead speaker, so
/// every probe tries both.
const strPorts = <int>[8888, 17008];

/// Ports to try for a host, the hinted one (from mDNS, a peer link, the last
/// session or the user) first, then the two STR ports.
List<int> portsToTry(int? preferred) {
  final out = <int>[];
  if (preferred != null && preferred > 0 && preferred < 65536) {
    out.add(preferred);
  }
  for (final p in strPorts) {
    if (!out.contains(p)) out.add(p);
  }
  return out;
}

/// A host the user typed, with the port if they gave one.
class HostPort {
  const HostPort(this.host, [this.port]);
  final String host;
  final int? port;

  @override
  bool operator ==(Object other) =>
      other is HostPort && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => port == null ? host : '$host:$port';
}

final _hostLabel = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

/// Parses what the user typed into the manual-add field.
///
/// Accepts `192.0.2.10`, `192.0.2.10:17008`, `speaker.local`,
/// `speaker.local:8888` and the same with a leading `http://` and/or a
/// trailing path (people paste the phone page URL). Returns null for anything
/// else, including `https://` (agents do not serve TLS), IPv6 literals, and
/// out-of-range ports.
HostPort? parseManualAddress(String input) {
  var s = input.trim();
  if (s.isEmpty || s.contains(RegExp(r'\s'))) return null;
  final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(s);
  if (schemeMatch != null) {
    if (schemeMatch.group(1)!.toLowerCase() != 'http') return null;
    s = s.substring(schemeMatch.end);
  }
  // Drop a path, query or fragment.
  final cut = s.indexOf(RegExp(r'[/?#]'));
  if (cut >= 0) s = s.substring(0, cut);
  if (s.isEmpty || s.contains('@') || s.contains('[')) return null;

  String host = s;
  int? port;
  final colon = s.lastIndexOf(':');
  if (colon >= 0) {
    host = s.substring(0, colon);
    final ps = s.substring(colon + 1);
    if (ps.isEmpty || !RegExp(r'^\d{1,5}$').hasMatch(ps)) return null;
    port = int.parse(ps);
    if (port < 1 || port > 65535) return null;
  }
  host = host.toLowerCase();
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.isEmpty || host.contains(':')) return null;

  if (RegExp(r'^[\d.]+$').hasMatch(host)) {
    return parseIPv4(host) == null ? null : HostPort(host, port);
  }
  if (host.length > 253) return null;
  final labels = host.split('.');
  if (labels.any((l) => !_hostLabel.hasMatch(l))) return null;
  return HostPort(host, port);
}

/// Parses a dotted-quad IPv4 address into its four octets, or null.
List<int>? parseIPv4(String s) {
  final parts = s.split('.');
  if (parts.length != 4) return null;
  final out = <int>[];
  for (final p in parts) {
    if (p.isEmpty || p.length > 3 || !RegExp(r'^\d+$').hasMatch(p)) {
      return null;
    }
    // "010" is ambiguous (octal on some stacks): refuse it.
    if (p.length > 1 && p.startsWith('0')) return null;
    final n = int.parse(p);
    if (n > 255) return null;
    out.add(n);
  }
  return out;
}

/// True for RFC 1918 private IPv4 addresses (10/8, 172.16/12, 192.168/16).
bool isPrivateIPv4(String ip) {
  final o = parseIPv4(ip);
  if (o == null) return false;
  if (o[0] == 10) return true;
  if (o[0] == 172 && o[1] >= 16 && o[1] <= 31) return true;
  if (o[0] == 192 && o[1] == 168) return true;
  return false;
}

/// True for 169.254/16, the address a speaker picks without DHCP.
bool isLinkLocalIPv4(String ip) {
  final o = parseIPv4(ip);
  return o != null && o[0] == 169 && o[1] == 254;
}

/// True when [host] is something the app may load in its web view: a private
/// or link-local IPv4 address, an mDNS `.local` name, or a bare single-label
/// name. Everything else is the internet and goes to the system browser.
bool isLanHost(String host) {
  final h = host.toLowerCase();
  if (h.isEmpty) return false;
  if (parseIPv4(h) != null) return isPrivateIPv4(h) || isLinkLocalIPv4(h);
  if (h.endsWith('.local') || h.endsWith('.local.')) return true;
  return !h.contains('.') && !h.contains(':');
}

/// Every host address of [ownIp]'s /24, in ascending order, without the
/// network address (.0), the broadcast address (.255) and [ownIp] itself.
///
/// Only private addresses are swept: on a phone whose only IPv4 is a carrier
/// address there is no home network to scan, and sweeping someone else's
/// network is not something this app does. Returns an empty list then.
/// [requirePrivate] exists for tests, which must use documentation addresses
/// (192.0.2.0/24) rather than anything that could be a real home network.
List<String> subnetHosts(String ownIp, {bool requirePrivate = true}) {
  final o = parseIPv4(ownIp);
  if (o == null || (requirePrivate && !isPrivateIPv4(ownIp))) return const [];
  final prefix = '${o[0]}.${o[1]}.${o[2]}.';
  return [
    for (var i = 1; i <= 254; i++)
      if (i != o[3]) '$prefix$i',
  ];
}

/// One IPv4 address of a local network interface.
class LocalAddress {
  const LocalAddress(this.interfaceName, this.address);
  final String interfaceName;
  final String address;
}

/// Picks the phone's Wi-Fi (or Ethernet) IPv4 address from the interface
/// list: private addresses only, Wi-Fi/Ethernet-looking interfaces first.
/// Cellular (`rmnet*`, `pdp_ip*`, `ccmni*`), VPN (`tun*`, `utun*`, `ppp*`,
/// `ipsec*`) and hotspot interfaces are skipped. Returns null when nothing
/// usable is left (phone not on Wi-Fi).
String? pickLanAddress(Iterable<LocalAddress> addresses,
    {bool requirePrivate = true}) {
  const skip = ['rmnet', 'pdp_ip', 'ccmni', 'tun', 'utun', 'ppp', 'ipsec',
      'ap', 'swlan', 'rndis', 'bridge', 'awdl', 'llw', 'dummy', 'lo'];
  const prefer = ['wlan', 'en', 'eth', 'wifi', 'wl'];
  String? fallback;
  for (final a in addresses) {
    if (parseIPv4(a.address) == null) continue;
    if (requirePrivate && !isPrivateIPv4(a.address)) continue;
    final name = a.interfaceName.toLowerCase();
    if (skip.any(name.startsWith)) continue;
    if (prefer.any(name.startsWith)) return a.address;
    fallback ??= a.address;
  }
  return fallback;
}

/// True when an interface that is neither mobile data nor a tunnel carries a
/// private IPv4 address: Wi-Fi, a cable, or the hotspot the device runs
/// itself, whatever its interface is called. [except] are interfaces known to
/// be mobile data, in lower case.
bool hasLocalInterface(Iterable<LocalAddress> addresses,
    {Set<String> except = const {}, bool requirePrivate = true}) {
  const skip = ['rmnet', 'v4-', 'pdp', 'ccmni', 'ccinet', 'wwan', 'tun',
      'utun', 'ppp', 'ipsec', 'wg', 'epdg', 'dummy', 'lo'];
  for (final a in addresses) {
    if (parseIPv4(a.address) == null) continue;
    if (requirePrivate && !isPrivateIPv4(a.address)) continue;
    final name = a.interfaceName.toLowerCase();
    if (!except.contains(name) && !skip.any(name.startsWith)) return true;
  }
  return false;
}

/// True when an interface that looks like a VPN tunnel (`tun*`, `utun*`,
/// `ppp*`, `ipsec*`, `wg*`) carries an IPv4 address. iOS keeps a few `utun`
/// interfaces for its own services, but those carry no IPv4 address.
bool hasVpnInterface(Iterable<LocalAddress> addresses) {
  const vpn = ['tun', 'utun', 'ppp', 'ipsec', 'wg'];
  for (final a in addresses) {
    if (parseIPv4(a.address) == null) continue;
    final name = a.interfaceName.toLowerCase();
    if (vpn.any(name.startsWith)) return true;
  }
  return false;
}
