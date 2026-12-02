import assert from 'node:assert/strict';
import { createHmac, createPrivateKey, createPublicKey, pbkdf2Sync } from 'node:crypto';
import { readFileSync } from 'node:fs';

assert.ok(process.argv.length === 2, 'This check accepts no arguments');
const fixture = new URL('../Tests/Fixtures/recovery-v1.json', import.meta.url);
const vector = JSON.parse(readFileSync(fixture, 'utf8'));
assert.ok(vector.mnemonic === 'abandon '.repeat(11) + 'about', 'Expected the public BIP-39 example');
assert.ok(vector.passphrase === '', 'Expected an empty BIP-39 passphrase');
assert.equal(vector.derivationPath, "m/44'/501'/0'/0'");

function base58(bytes) {
  const alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
  let number = BigInt('0x' + bytes.toString('hex'));
  let digits = '';
  while (number > 0n) {
    digits = alphabet[Number(number % 58n)] + digits;
    number /= 58n;
  }
  for (const byte of bytes) {
    if (byte !== 0) break;
    digits = '1' + digits;
  }
  return digits;
}

function deriveAddress({ mnemonic, passphrase, derivationPath }) {
  const seed = pbkdf2Sync(mnemonic, 'mnemonic' + passphrase, 2048, 64, 'sha512');
  let node = createHmac('sha512', 'ed25519 seed').update(seed).digest();
  for (const segment of derivationPath.split('/').slice(1)) {
    // SLIP-0010 hardened child: 0x00 || parent key || big-endian child index.
    const data = Buffer.alloc(37);
    node.copy(data, 1, 0, 32);
    data.writeUInt32BE(0x80000000 + Number(segment.slice(0, -1)), 33);
    node = createHmac('sha512', node.subarray(32)).update(data).digest();
  }

  // RFC 8410 PKCS #8 wrapper for a 32-byte Ed25519 seed.
  const header = Buffer.from('302e020100300506032b657004220420', 'hex');
  const key = createPrivateKey({
    key: Buffer.concat([header, node.subarray(0, 32)]),
    format: 'der',
    type: 'pkcs8',
  });
  const { x } = createPublicKey(key).export({ format: 'jwk' });
  return base58(Buffer.from(x, 'base64url'));
}

assert.equal(deriveAddress(vector), vector.expectedAddress, 'Recovery address mismatch');
console.log('Verified recovery-v1 address:', vector.expectedAddress);
