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

  group('agentNeedsUpdate', () {
    test('the minimum parses', () {
      expect(AgentVersion.tryParse(minAgentVersion), isNotNull);
    });

    test('below the minimum', () {
      expect(agentNeedsUpdate('v1.16.1', minimum: 'v1.17.0'), isTrue);
      expect(
        agentNeedsUpdate('v1.16.1-54-gabc1234', minimum: 'v1.17.0'),
        isTrue,
      );
      expect(agentNeedsUpdate('v1.9.9', minimum: 'v1.17.0'), isTrue);
      // An unstamped build reports 1.0.0.
      expect(agentNeedsUpdate('1.0.0', minimum: 'v1.17.0'), isTrue);
    });

    test('at or above the minimum, suffixes included', () {
      expect(agentNeedsUpdate('v1.17.0', minimum: 'v1.17.0'), isFalse);
      expect(agentNeedsUpdate('v1.17.0-dirty', minimum: 'v1.17.0'), isFalse);
      expect(
        agentNeedsUpdate('v1.17.0-12-g0123abc', minimum: 'v1.17.0'),
        isFalse,
      );
      expect(agentNeedsUpdate('v1.18.2', minimum: 'v1.17.0'), isFalse);
      expect(agentNeedsUpdate('v2.0.0', minimum: 'v1.17.0'), isFalse);
    });

    test('an unreadable version that answered gets the hint', () {
      expect(agentNeedsUpdate('dev'), isTrue);
      expect(agentNeedsUpdate('abc1234-dirty'), isTrue);
    });

    test('an unknown version does not', () {
      expect(agentNeedsUpdate(''), isFalse);
      expect(agentNeedsUpdate('   '), isFalse);
    });

    test('defaults to minAgentVersion', () {
      expect(agentNeedsUpdate(minAgentVersion), isFalse);
    });
  });
}
