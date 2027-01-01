/// The oldest STR agent this app is built for. The one place that says so.
///
/// v1.17.0 is the release that hides the donation card when the phone page
/// runs inside the app and hardens the agent's local API. A speaker on an
/// older agent still works in the app; it gets a hint to update STR
/// ([agentUpdate]).
const minAgentVersion = 'v1.17.0';

/// The first STR release that updates itself from its own phone page (More >
/// Software update). Anything older needs the desktop app once.
const firstSelfUpdateVersion = 'v1.0.13';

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

/// What to tell the user about the STR version on a speaker.
enum AgentUpdate {
  /// Nothing: recent enough, or the speaker has not answered.
  none,

  /// Too old for this app, and the speaker updates itself from its page.
  onPage,

  /// From before [firstSelfUpdateVersion]: the desktop app has to update it.
  byComputer,

  /// It answered with a version that says nothing (an unstamped or hand-made
  /// build). Its page most likely has the update card.
  unknown,
}

/// What a speaker whose agent reported [reported] needs. An empty string means
/// the version is not known (the speaker has not answered), and that is no
/// reason for a hint. `1.0.0` is what an unstamped build reports; no release
/// carries that number.
AgentUpdate agentUpdate(String reported) {
  if (reported.trim().isEmpty) return AgentUpdate.none;
  final v = AgentVersion.tryParse(reported);
  if (v == null || v == const AgentVersion(1, 0, 0)) return AgentUpdate.unknown;
  if (v < AgentVersion.tryParse(firstSelfUpdateVersion)!) {
    return AgentUpdate.byComputer;
  }
  if (v < AgentVersion.tryParse(minAgentVersion)!) return AgentUpdate.onPage;
  return AgentUpdate.none;
}
