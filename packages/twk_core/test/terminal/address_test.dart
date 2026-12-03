// The address files of local services: only a loopback TCP address with a
// port of 1..65535 is read from one (the file lives in a directory anyone
// may have planted it in), and what is written is private to its owner.
import 'dart:io';

import 'package:test/test.dart';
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
  });
}
