import 'dart:convert';

import 'package:docuveil/data/pin_lock.dart';
import 'package:docuveil/data/sync_service.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil_engine/docuveil_engine.dart' show DocType, ExtractedDoc;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A relay that needs an account, in memory, like server/app/accounts.py.
MockClient accountRelay() {
  final users = <String, String>{};
  final tokens = <String, String>{};
  return MockClient((req) async {
    final path = req.url.path;
    if (path == '/health') return http.Response('{"ok":true,"login":true}', 200);
    if (path == '/v1/account/register' || path == '/v1/account/login') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      final email = (b['email'] as String).toLowerCase();
      if (path.endsWith('register')) {
        if (users.containsKey(email)) return http.Response('{"detail":"An account with this email already exists."}', 409);
        users[email] = b['password'] as String;
      } else if (users[email] != b['password']) {
        return http.Response('{"detail":"Wrong email or password."}', 401);
      }
      final t = 'tok-${tokens.length}';
      tokens[t] = email;
      return http.Response(jsonEncode({'token': t, 'email': email}), 200);
    }
    if (path == '/v1/account/logout') return http.Response('{"ok":true}', 200);
    final auth = req.headers['authorization'];
    if (auth == null || !tokens.containsKey(auth.substring(7))) {
      return http.Response('{"detail":"Sign in to sync."}', 401);
    }
    if (req.method == 'POST') return http.Response('{"seq":1}', 200);
    return http.Response('{"changes":[]}', 200);
  });
}

VaultDoc paper() => VaultDoc(
  const ExtractedDoc(id: 'm', type: DocType.marksheet, fields: {'seat_number': 'S1', 'cgpa': '8.74'}),
  'PC',
);

void main() {
  late SyncService sync;

  setUp(() async {
    sync = SyncService(store: MemoryPinStore(), client: accountRelay());
    await sync.load();
    await sync.secretOrCreate();
    await sync.setRelayUrl('https://relay.example');
  });

  test('without an account the relay refuses, and the app asks to sign in', () async {
    expect(await sync.relayNeedsAccount(), isTrue);
    await sync.autoTick([paper()]);
    expect(sync.needsSignIn.value, isTrue);
    expect(sync.status.value, contains('Sign in'));
  });

  test('after creating an account, sync works and the sign-in is remembered', () async {
    expect(await sync.signIn('Asha@Example.com', 'correct horse', create: true), isNull);
    expect(sync.accountEmail.value, 'asha@example.com');
    final r = await sync.syncNow([paper()]);
    expect(r.pushed, 1);

    final again = SyncService(store: sync.storeForTest, client: accountRelay());
    await again.load();
    expect(again.accountEmail.value, 'asha@example.com');
    expect(again.accountToken, isNotNull);
  });

  test('a wrong password and an existing email give the relay\'s message', () async {
    expect(await sync.signIn('a@b.co', 'correct horse', create: true), isNull);
    expect(await sync.signIn('a@b.co', 'correct horse', create: true), contains('already exists'));
    expect(await sync.signIn('a@b.co', 'wrong one'), contains('Wrong email or password'));
  });

  test('signing out forgets the account on this device', () async {
    await sync.signIn('a@b.co', 'correct horse', create: true);
    await sync.signOut();
    expect(sync.accountEmail.value, isNull);
    expect(sync.accountToken, isNull);
  });
}
