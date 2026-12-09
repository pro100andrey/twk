// TWK_SHELL's value, as twk_core's LocalAddress.toVariable writes it and
// fromVariable reads it: the same strings as its test
// (packages/twk_core/test/terminal/socket_wire_test.dart).
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

import { fromVariable, shellVariable, toVariable } from '../../../core/address';

describe('the address of a shell in TWK_SHELL', () => {
  it('the address, then the token after the last #', () => {
    assert.equal(shellVariable, 'TWK_SHELL');
    const unix = { where: 'unix:/run/a#b/x.sock', token: 'abc' };
    assert.equal(toVariable(unix), 'unix:/run/a#b/x.sock#abc');
    assert.deepEqual(fromVariable(toVariable(unix)), unix);
    const tcp = { where: 'tcp:127.0.0.1:4567', token: 'xyz' };
    assert.equal(toVariable(tcp), 'tcp:127.0.0.1:4567#xyz');
    assert.deepEqual(fromVariable(toVariable(tcp)), tcp);
  });

  it('nothing for what twk_core takes for none', () => {
    for (const nothing of [
      '',
      'unix:/run/x.sock',
      'unix:/run/x.sock#',
      '#abc',
      'unix:#abc',
      'tcp:127.0.0.1#abc',
      'tcp:nohost:1#abc',
      'unix:/run/x\n.sock#abc',
      'unix:/run/x.sock#ab\rc',
      '/run/x.sock#abc',
    ]) {
      assert.equal(fromVariable(nothing), undefined, JSON.stringify(nothing));
    }
  });

  // the same strings as 'address_test.dart' of twk_core
  it('takes loopback hosts and ports 1..65535 only', () => {
    for (const where of ['tcp:127.0.0.1:1', 'tcp:127.0.0.1:65535', 'tcp:127.255.0.3:4040', 'tcp:::1:4040']) {
      assert.deepEqual(fromVariable(`${where}#t`), { where, token: 't' }, where);
    }
    for (const where of [
      'tcp:10.0.0.1:4040',
      'tcp:192.168.1.5:4040',
      'tcp:8.8.8.8:4040',
      'tcp:0.0.0.0:4040',
      'tcp:128.0.0.1:4040',
      'tcp:127.0.0.256:4040',
      'tcp:::2:4040',
      'tcp:fe80::1:4040',
      'tcp:::ffff:10.0.0.1:4040',
      'tcp:localhost:4040',
      'tcp:127.0.0.1:0',
      'tcp:127.0.0.1:65536',
      'tcp:127.0.0.1:100000',
      'tcp:127.0.0.1:-1',
      'tcp:127.0.0.1:+80',
      'tcp:127.0.0.1:',
    ]) {
      assert.equal(fromVariable(`${where}#t`), undefined, where);
    }
  });

  // the hosts of packages/twk_core/test/terminal/loopback_hosts.golden.json,
  // which twk_core's address_test.dart holds its side to
  it('takes the loopback host spellings of the shared list, and refuses the others', () => {
    const hosts = JSON.parse(
      fs.readFileSync(path.resolve(__dirname, '../../../../../../packages/twk_core/test/terminal/loopback_hosts.golden.json'), 'utf8'),
    ) as { accepted: string[]; refused: string[] };
    for (const host of hosts.accepted) {
      const where = `tcp:${host}:4040`;
      assert.deepEqual(fromVariable(`${where}#t`), { where, token: 't' }, host);
    }
    for (const host of hosts.refused) {
      assert.equal(fromVariable(`tcp:${host}:4040#t`), undefined, JSON.stringify(host));
    }
  });
});
