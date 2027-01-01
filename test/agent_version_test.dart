import 'package:flutter_test/flutter_test.dart';
import 'package:streborn_mobile/src/discovery/agent_version.dart';

void main() {
  group('AgentVersion.tryParse', () {
    test('reads tags with and without v, and two-part versions', () {
      expect(AgentVersion.tryParse('v1.17.0'), const AgentVersion(1, 17, 0));
      expect(AgentVersion.tryParse('1.17.0'), const AgentVersion(1, 17, 0));
      expect(AgentVersion.tryParse(' v2.3 '), const AgentVersion(2, 3, 0));
    });

    test('ignores git describe and build suffixes', () {
      expect(
        AgentVersion.tryParse('v1.16.1-54-gabc1234'),
        const AgentVersion(1, 16, 1),
      );
      expect(
        AgentVersion.tryParse('v1.16.1-54-gabc1234-dirty'),
        const AgentVersion(1, 16, 1),
      );
      expect(
        AgentVersion.tryParse('1.17.0-dirty'),
        const AgentVersion(1, 17, 0),
      );
      expect(
        AgentVersion.tryParse('v1.17.0+build.7'),
        const AgentVersion(1, 17, 0),
      );
    });

    test('refuses what has no major.minor at the start', () {
      for (final raw in [
        '',
        'dev',
        'abc1234',
        'abc1234-dirty',
        'v',
        'v1',
        'version 1.17.0',
        '1.17.0garbage',
      ]) {
        expect(AgentVersion.tryParse(raw), isNull, reason: raw);
      }
    });

    test('compares numerically, not as text', () {
      expect(
        const AgentVersion(1, 9, 0) < const AgentVersion(1, 10, 0),
        isTrue,
      );
      expect(
        const AgentVersion(1, 17, 0) < const AgentVersion(1, 17, 0),
        isFalse,
      );
      expect(
        const AgentVersion(2, 0, 0).compareTo(const AgentVersion(1, 99, 99)),
        greaterThan(0),
      );
    });
  });

  group('agentUpdate', () {
    void expectAll(AgentUpdate want, List<String> versions) {
      for (final v in versions) {
        expect(agentUpdate(v), want, reason: '"$v"');
      }
    }

    test('updates itself from the first self-update release on', () {
      expectAll(AgentUpdate.onPage, [
        firstSelfUpdateVersion, 'v1.0.13', '1.0.13-dirty', 'v1.0.14', //
        'v1.6.3', 'v1.9.9', 'v1.16.1', 'v1.16.1-54-gabc1234',
      ]);
    });

    test('needs the computer before it', () {
      expectAll(AgentUpdate.byComputer, [
        'v1.0.12', 'v1.0.12-9-g0123abc', 'v1.0.1', 'v0.9.20', //
      ]);
    });

    test('says nothing at or above the minimum, suffixes included', () {
      expectAll(AgentUpdate.none, [
        minAgentVersion, 'v1.17.0', 'v1.17.0-dirty', 'v1.17.0-12-g0123abc', //
        'v1.18.2', 'v2.0.0',
      ]);
    });

    test('a version that says nothing is not called old', () {
      // An unstamped build reports 1.0.0; no release has that number.
      expectAll(AgentUpdate.unknown,
          ['dev', 'abc1234-dirty', '1.0.0', 'v1.0.0-3-g0123abc']);
    });

    test('no hint while the version is not known', () {
      expectAll(AgentUpdate.none, ['', '   ']);
    });
  });
}
