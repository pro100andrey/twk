import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_ssh/src/wire.dart';
import 'package:twk_ssh/twk_ssh.dart';

import 'support.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('twk_ssh_keys'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('a host key', () {
    test('generated into a file is written 0600, and loaded from it', () async {
      final path = '${dir.path}/keys/host_ed25519';
      final made = await SshHostKey.loadOrGenerate(path);
      expect(made.algorithm, 'ssh-ed25519');
      if (!Platform.isWindows) {
        expect(File(path).statSync().mode & 0x1FF, 0x180); // rw-------
      }
      final loaded = await SshHostKey.loadOrGenerate(path);
      expect(loaded.fingerprint, made.fingerprint);
      expect(await SshHostKey.load(path), isA<SshHostKey>());
    });

    test('generated is what ssh-keygen reads', () async {
      final path = '${dir.path}/host';
      final key = await SshHostKey.loadOrGenerate(path);
      final r = await sshKeygen(['-y', '-f', path]);
      if (r == null) {
        markTestSkipped('ssh-keygen is not installed');
        return;
      }
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect((r.stdout as String).trim(), startsWith(key.publicKeyLine));
    });

    test('of a file ssh-keygen wrote, encrypted', () async {
      final path = '${dir.path}/enc';
      final r = await sshKeygen([
        ...['-q', '-t', 'ed25519', '-N', 'secret', '-f', path],
      ]);
      if (r == null) {
        markTestSkipped('ssh-keygen is not installed');
        return;
      }
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final key = await SshHostKey.load(path, passphrase: 'secret');
      expect(
        File('$path.pub').readAsStringSync(),
        startsWith(key.publicKeyLine),
      );
      expect(
        () => SshHostKey.fromPem(File(path).readAsStringSync()),
        throwsFormatException,
      );
    });

    test('is refused when the text holds none', () {
      expect(() => SshHostKey.fromPem('hello'), throwsFormatException);
    });
  });

  group('authorized_keys', () {
    final alice = ClientKey.ed25519();
    final bob = ClientKey.ed25519();
    final carol = ClientKey.ed25519();

    test('takes the key lines, skipping the others', () {
      final keys = AuthorizedKeys.parse(
        [
          '# a comment',
          '',
          '${alice.publicKey} alice@laptop',
          '   ${bob.publicKey}',
          'from="10.0.0.1" ${carol.publicKey}',
          'restrict ${carol.publicKey}',
          'ssh-rsa ${base64.encode(alice.publicKey.blob)}', // a type mismatch
          'ssh-ed25519 not-base64',
          'ssh-ed25519',
        ].join('\n'),
      );
      expect(keys.keys, unorderedEquals([alice.publicKey, bob.publicKey]));
      expect(keys.contains(carol.publicKey), isFalse);
    });

    test('a parsed key equals the one decoded, and prints as it was', () {
      final line = '${alice.publicKey}';
      expect(SshPublicKey.parse('$line comment'), alice.publicKey);
      expect(line, startsWith('ssh-ed25519 AAAAC3NzaC1lZDI1NTE5'));
      expect(alice.publicKey.fingerprint, startsWith('SHA256:'));
    });
  });

  group('a signature', () {
    final alice = ClientKey.ed25519();
    final data = Uint8List.fromList(utf8.encode('signed data'));

    test('verifies with its key, data and algorithm only', () {
      final signature = alice.pair.sign(data).encode();
      final key = alice.publicKey;
      expect(key.verify('ssh-ed25519', data, signature), isTrue);
      expect(key.verify('ssh-rsa', data, signature), isFalse);
      final other = Uint8List.fromList(data)..[0] ^= 1;
      expect(key.verify('ssh-ed25519', other, signature), isFalse);
      final forged = Uint8List.fromList(signature)..[signature.length - 1] ^= 1;
      expect(key.verify('ssh-ed25519', data, forged), isFalse);
      expect(
        ClientKey.ed25519().publicKey.verify('ssh-ed25519', data, signature),
        isFalse,
      );
      expect(key.verify('ssh-ed25519', data, Uint8List(3)), isFalse);
    });

    test('of an RSA key in rsa-sha2-256 and -512, not SHA-1', () async {
      final rsa = await ClientKey.keygen(dir, 'rsa', 2048);
      if (rsa == null) {
        markTestSkipped('ssh-keygen is not installed');
        return;
      }
      expect(rsa.publicKey.algorithms, ['rsa-sha2-512', 'rsa-sha2-256']);
      // dartssh2 signs with rsa-sha2-256
      final signature = rsa.pair.sign(data).encode();
      expect(rsa.publicKey.verify('rsa-sha2-256', data, signature), isTrue);
      expect(rsa.publicKey.verify('rsa-sha2-512', data, signature), isFalse);
      expect(rsa.publicKey.verify('ssh-rsa', data, signature), isFalse);
    });
  });

  group('a public key decoded before the login', () {
    Uint8List rsa(int modulusBytes, {int exponentBytes = 3}) =>
        (SshWriter()
              ..string(utf8.encode('ssh-rsa'))
              ..mpint([1, ...List.filled(exponentBytes - 1, 0xff)])
              ..mpint([0xc0, ...List.filled(modulusBytes - 1, 0xff)]))
            .takeBytes();

    test('an RSA modulus past 2048 bytes is refused, 2048 taken', () {
      expect(SshPublicKey.decode(rsa(2048)).type, 'ssh-rsa');
      expect(() => SshPublicKey.decode(rsa(2049)), throwsFormatException);
      // the size is held before a number is built: a modulus that took
      // seconds to build (the packet cap lets 250 KB through) is refused
      // at once, with no time to measure
      expect(() => SshPublicKey.decode(rsa(200000)), throwsFormatException);
    });

    test('an RSA exponent past 8 bytes is refused', () {
      expect(SshPublicKey.decode(rsa(256, exponentBytes: 8)).type, 'ssh-rsa');
      expect(
        () => SshPublicKey.decode(rsa(256, exponentBytes: 9)),
        throwsFormatException,
      );
    });

    test('bytes after the key are refused, of every type', () {
      final ed = SshWriter()
        ..string(utf8.encode('ssh-ed25519'))
        ..string(Uint8List(32));
      // P-256's generator, a point on the curve
      const g =
          '046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296'
          '4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5';
      final ec = SshWriter()
        ..string(utf8.encode('ecdsa-sha2-nistp256'))
        ..string(utf8.encode('nistp256'))
        ..string([
          for (var i = 0; i < g.length; i += 2)
            int.parse(g.substring(i, i + 2), radix: 16),
        ]);
      for (final blob in [rsa(256), ed.takeBytes(), ec.takeBytes()]) {
        expect(SshPublicKey.decode(blob).type, isNotEmpty);
        expect(
          () => SshPublicKey.decode(Uint8List.fromList([...blob, 0])),
          throwsFormatException,
        );
      }
    });
  });
}
