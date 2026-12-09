// The address files of local services: only a loopback TCP address with a
// port of 1..65535 is read from one (the file lives in a directory anyone
// may have planted it in), and what is written is private to its owner.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_core/libc.dart' as libc;
import 'package:twk_core/twk_core.dart';

void main() {
  group('decode', () {
    test('takes loopback hosts and ports 1..65535', () {
      for (final where in [
        'tcp:127.0.0.1:1',
        'tcp:127.0.0.1:65535',
        'tcp:127.255.0.3:4040',
        'tcp:::1:4040',
      ]) {
        expect(LocalAddress.decode('$where\nt\n'), isNotNull, reason: where);
      }
    });

    test('refuses a host off the loopback interface', () {
      for (final where in [
        'tcp:10.0.0.1:4040',
        'tcp:192.168.1.5:4040',
        'tcp:8.8.8.8:4040',
        'tcp:0.0.0.0:4040',
        'tcp:128.0.0.1:4040',
        'tcp:::2:4040',
        'tcp:fe80::1:4040',
        'tcp:::ffff:10.0.0.1:4040',
        'tcp:localhost:4040',
        'tcp:example.com:4040',
      ]) {
        expect(LocalAddress.decode('$where\nt\n'), isNull, reason: where);
      }
    });

    test('takes the loopback host spellings of the list the extension reads '
        'too, and refuses the others', () {
      final hosts = jsonDecode(
        File('test/terminal/loopback_hosts.golden.json').readAsStringSync(),
      ) as Map<String, Object?>;
      for (final host in hosts['accepted']! as List) {
        expect(
          LocalAddress.decode('tcp:$host:4040\nt\n'),
          isNotNull,
          reason: '$host',
        );
      }
      for (final host in hosts['refused']! as List) {
        expect(
          LocalAddress.decode('tcp:$host:4040\nt\n'),
          isNull,
          reason: '"$host"',
        );
      }
    });

    test('refuses a port outside 1..65535 or not made of digits', () {
      for (final port in ['0', '65536', '99999', '100000', '-1', '+80', '']) {
        expect(
          LocalAddress.decode('tcp:127.0.0.1:$port\nt\n'),
          isNull,
          reason: port,
        );
      }
    });

    test('fromVariable and read refuse them too', () {
      expect(LocalAddress.fromVariable('tcp:10.0.0.1:4040#t'), isNull);
      expect(LocalAddress.fromVariable('tcp:127.0.0.1:0#t'), isNull);
      expect(LocalAddress.fromVariable('tcp:127.0.0.1:4040#t'), isNotNull);
      final dir = Directory.systemTemp.createTempSync('twk_addr_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/logs').writeAsStringSync('tcp:10.0.0.1:4040\nt\n');
      expect(LocalAddress.read('${dir.path}/logs'), isNull);
    });
  });

  group('write', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('twk_addr_');
      addTearDown(() => dir.deleteSync(recursive: true));
    });

    test('keeps the file at 0600 and the directory it made at 0700', () async {
      final file = '${dir.path}/.dart_tool/twk/logs';
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      await address.write(file);
      expect(LocalAddress.read(file), address);
      expect(File(file).statSync().mode & 0x1FF, 0x180, reason: 'file 0600');
      expect(
        File(file).parent.statSync().mode & 0x1FF,
        0x1C0,
        reason: 'directory 0700',
      );
      // replaced, still private
      await address.write(file);
      expect(File(file).statSync().mode & 0x1FF, 0x180);
    }, testOn: '!windows');

    test('removes the directory it made, and the file, when restricting '
        'fails; a directory already there stays', () async {
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      final real = LocalAddress.chmod;
      addTearDown(() => LocalAddress.chmod = real);

      // the directory's own chmod fails: it is removed again
      LocalAddress.chmod = (path, mode) => 1;
      final file = '${dir.path}/fresh/logs';
      await expectLater(
        address.write(file),
        throwsA(isA<FileSystemException>()),
      );
      expect(Directory('${dir.path}/fresh').existsSync(), isFalse);

      // the file's fails, in a directory that was there: the file is gone,
      // the directory stays
      Directory('${dir.path}/old').createSync();
      LocalAddress.chmod = (path, mode) => path.endsWith('/old') ? 0 : 1;
      await expectLater(
        address.write('${dir.path}/old/logs'),
        throwsA(isA<FileSystemException>()),
      );
      expect(Directory('${dir.path}/old').listSync(), isEmpty);
    }, testOn: '!windows');

    test('a chmod that throws an Error leaves no directory or file behind '
        'either', () async {
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      final real = LocalAddress.chmod;
      addTearDown(() => LocalAddress.chmod = real);
      LocalAddress.chmod = (path, mode) => throw UnsupportedError('no chmod');
      await expectLater(
        address.write('${dir.path}/fresh/logs'),
        throwsA(isA<UnsupportedError>()),
      );
      expect(Directory('${dir.path}/fresh').existsSync(), isFalse);
      Directory('${dir.path}/old').createSync();
      await expectLater(
        address.write('${dir.path}/old/logs'),
        throwsA(isA<UnsupportedError>()),
      );
      expect(Directory('${dir.path}/old').listSync(), isEmpty);
    }, testOn: '!windows');

    test('a chmod that fails is a FileSystemException, not a process '
        'exception', () {
      expect(libc.chmodPath('${dir.path}/missing', 384), isNot(0));
    }, testOn: '!windows');

    test('leaves what was planted at its temporary names as it was, and '
        'takes the next name', () async {
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      final file = '${dir.path}/logs';
      final secret = File('${dir.path}/secret')..writeAsStringSync('mine');
      // the names this process's next writes take
      final planted = [
        for (var n = 0; n < 60; n++)
          if (n.isEven)
            (File('$file.$pid.$n')..writeAsStringSync('planted')).path
          else
            (Link('$file.$pid.$n')..createSync(secret.path)).path,
      ];
      await address.write(file);
      expect(LocalAddress.read(file), address);
      for (var n = 0; n < planted.length; n++) {
        expect(
          FileSystemEntity.typeSync(planted[n], followLinks: false),
          n.isEven ? FileSystemEntityType.file : FileSystemEntityType.link,
          reason: planted[n],
        );
      }
      expect(secret.readAsStringSync(), 'mine');
      expect(File('$file.$pid.0').readAsStringSync(), 'planted');
    }, testOn: '!windows');

    test('gives up where every name it may take is taken, and touches '
        'none', () async {
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      final file = '${dir.path}/logs';
      final planted = [
        for (var n = 0; n < 500; n++)
          (File('$file.$pid.$n')..writeAsStringSync('planted $n')).path,
      ];
      await expectLater(
        address.write(file),
        throwsA(
          isA<PathExistsException>().having((e) => e.path, 'path', file),
        ),
      );
      for (var n = 0; n < planted.length; n++) {
        expect(File(planted[n]).readAsStringSync(), 'planted $n');
      }
    }, testOn: '!windows');

    test('names the file asked for where its directory can not be written '
        'to', () async {
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      final locked = Directory('${dir.path}/locked')..createSync();
      Process.runSync('chmod', ['500', locked.path]);
      addTearDown(() => Process.runSync('chmod', ['700', locked.path]));
      final file = '${locked.path}/logs';
      if (File('${locked.path}/probe').existsSync() || _canWriteIn(locked)) {
        markTestSkipped('the directory can be written to (root)');
        return;
      }
      await expectLater(
        address.write(file),
        throwsA(
          isA<FileSystemException>().having((e) => e.path, 'path', file),
        ),
      );
      expect(locked.listSync(), isEmpty);
    }, testOn: '!windows');

    test('leaves the mode of a directory already there, and says so', () async {
      final old = Directory('${dir.path}/.dart_tool/twk')
        ..createSync(recursive: true);
      Process.runSync('chmod', ['755', old.path]);
      final address = LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc');
      await address.write('${old.path}/logs');
      expect(old.statSync().mode & 0x1FF, 0x1ED);
      expect(File('${old.path}/logs').statSync().mode & 0x1FF, 0x180);
    }, testOn: '!windows');
  });
}

/// Whether a file can be made in [directory], as this user.
bool _canWriteIn(Directory directory) {
  final probe = File('${directory.path}/probe');
  try {
    probe
      ..createSync()
      ..deleteSync();
    return true;
  } on FileSystemException {
    return false;
  }
}
