import 'dart:convert';

import 'package:p2p_crdt_sync/src/io/security/group.dart';
import 'package:test/test.dart';

void main() {
  group('Group', () {
    test('joins the same group from its invite code', () {
      final created = Group.create();

      final joined = Group.join(created.inviteCode);

      expect(joined.id, created.id);
      expect(joined.key, created.key);
      expect(joined.transportId, created.transportId);
    });

    test('creates different groups', () {
      final first = Group.create();
      final second = Group.create();

      expect(second.id, isNot(first.id));
      expect(second.key, isNot(first.key));
      expect(second.transportId, isNot(first.transportId));
    });

    test('gives an invite code safe for links and a UUID transport id', () {
      final created = Group.create();

      expect(created.inviteCode, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
      expect(
        created.transportId.value,
        matches(RegExp(r'^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$')),
      );
    });

    test('rejects text that is not an invite code', () {
      final valid = base64Url.decode(
        base64Url.normalize(Group.create().inviteCode),
      );
      final otherVersion = [2, ...valid.skip(1)];

      for (final code in [
        '',
        'hello, world',
        base64Url.encode(valid.sublist(0, 10)),
        base64Url.encode(otherVersion),
      ]) {
        expect(() => Group.join(code), throwsFormatException, reason: code);
      }
    });
  });
}
