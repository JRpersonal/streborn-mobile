/// The oldest STR agent this app is built for. The one place that says so.
///
/// v1.17.0 is the release that hides the donation card when the phone page
/// runs inside the app and hardens the agent's local API. A speaker on an
/// older agent still works in the app; it gets a hint to update STR with the
/// desktop app (the only thing that updates an agent).
const minAgentVersion = 'v1.17.0';

/// A release version as the agent reports it in `/api/agent/version`.
///
/// The agent's version is `git describe --tags --always --dirty` at build
/// time, so besides a plain tag (`v1.17.0`) it can read `v1.16.1-54-gabc1234`
/// (54 commits after v1.16.1), `v1.17.0-dirty`, a bare commit hash, `dev`,
/// or `1.0.0` for a build that was not stamped at all. Only the numbers count:
/// a suffix never moves a version past the tag it starts with.
class AgentVersion implements Comparable<AgentVersion> {
  const AgentVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  static final _pattern = RegExp(
    r'^[vV]?(\d{1,6})\.(\d{1,6})(?:\.(\d{1,6}))?(?:[-+~_ ].*)?$',
  );

  /// Parses `v1.17.0`, `1.17.0`, `1.17`, and any of them followed by a
  /// suffix (`-54-gabc1234`, `-dirty`, `+meta`). Returns null for anything
  /// without a leading `major.minor` (`dev`, a commit hash, empty).
  static AgentVersion? tryParse(String raw) {
    final m = _pattern.firstMatch(raw.trim());
    if (m == null) return null;
    return AgentVersion(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3] ?? '0'),
    );
  }

  @override
  int compareTo(AgentVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator <(AgentVersion other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is AgentVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => 'v$major.$minor.$patch';
}

/// Whether a speaker whose agent reported [reported] should get the "update
/// STR" hint: its version is below [minimum], or it answered with a version
/// that cannot be read (an unstamped or hand-made build). An empty string
/// means the version is not known (the speaker has not answered), and that
/// is no reason for a hint.
bool agentNeedsUpdate(String reported, {String minimum = minAgentVersion}) {
  if (reported.trim().isEmpty) return false;
  final v = AgentVersion.tryParse(reported);
  if (v == null) return true;
  return v < AgentVersion.tryParse(minimum)!;
}
