#!/usr/bin/env python3
"""Public, synthetic assets only. Never reads the user's existing VM or credentials."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parent.parent


def docker_run(arguments, *, timeout, **kwargs):
    name = 'mb-native-assets-' + uuid.uuid4().hex[:12]
    try:
        subprocess.run(['docker', 'run', '--rm', '--name', name, '--label',
                        'monkey-business.check=1', *arguments],
                       check=True, timeout=timeout, **kwargs)
    finally:
        subprocess.run(['docker', 'rm', '-f', name], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=8)


def prepare_direct_dns(assets, image):
    subprocess.run(['go', 'build', '-trimpath', '-o', str(assets / 'dns-fixture'),
                    str(ROOT / 'test/native/direct-dns-fixture.go')],
                   env=dict(os.environ, CGO_ENABLED='0', GOOS='linux', GOARCH='arm64'),
                   check=True, timeout=90)
    docker_run(['-v', str(assets) + ':/assets', image, 'timeout', '10', 'sh', '-ec',
                'openssl req "$@" && chmod 644 /assets/dns-key.pem', 'openssl',
                '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '7',
                '-keyout', '/assets/dns-key.pem', '-out', '/assets/dns-ca.pem',
                '-subj', '/CN=Native DIRECT DNS',
                '-addext', 'subjectAltName=DNS:doh.fixture.test,DNS:backup.fixture.test,IP:198.18.0.5,IP:8.8.8.8'],
               timeout=20, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    # Minimal wire-format Xray geo fixtures, with only the intended test names.
    def field(number, value):
        return bytes([number * 8 + 2, len(value)]) + value

    def geoip(region, address, prefix):
        return field(1, field(1, region) + field(2, field(1, bytes(address)) + bytes([16, prefix])))

    def geosite(region, expression):
        return field(1, field(1, region) + field(2, b'\x08\x01' + field(2, expression)))

    (assets / 'geoip-native.dat').write_bytes(geoip(b'PRIVATE', [10, 0, 0, 0], 8)
                                             + geoip(b'RU', [198, 18, 0, 2], 32))
    (assets / 'geosite-native.dat').write_bytes(geosite(b'PRIVATE', rb'^private[0-9]+\.fixture\.test$')
                                               + geosite(b'CATEGORY-RU', rb'^(local|alias|nx|empty)[0-9]+\.fixture\.test$'))
    return ['dns-fixture', 'dns-ca.pem', 'dns-key.pem']


def prepare_relay_fixture(assets):
    docker_run(['-v', str(assets) + ':/assets',
                '-v', str(ROOT / 'test/integ/cgroup_relay_client.c') + ':/fixture.c:ro',
                'alpine:edge', 'timeout', '90', 'sh', '-ec',
                'apk add --no-cache gcc musl-dev >/dev/null; cc -static -O2 -Wall -Wextra -o /assets/relay-client /fixture.c'],
               timeout=100)
    cidr = b'\x0a\x04\x0a\x00\x00\x00\x10\x08'
    entry = b'\x0a\x07PRIVATE' + b'\x12' + bytes([len(cidr)]) + cidr
    (assets / 'geoip-native.dat').write_bytes(b'\x0a' + bytes([len(entry)]) + entry)
    entry = b'\x0a\x07PRIVATE'
    (assets / 'geosite-native.dat').write_bytes(b'\x0a' + bytes([len(entry)]) + entry)
    return ['relay-client']


def main():
    direct_dns = os.environ.get('MB_TEST_CASE') == 'direct-dns'
    if direct_dns and not (os.environ.get('MB_TEST_DISK') and os.environ.get('MB_TEST_ASSETS')):
        print('Set MB_TEST_DISK and MB_TEST_ASSETS to a new workspace for direct-dns.', file=sys.stderr)
        return 2
    assets = Path(os.environ.get('MB_TEST_ASSETS', '/private/tmp/mb-cgroup-vm/assets')).resolve()
    disk = Path(os.environ.get('MB_TEST_DISK', str(assets.parent / 'disk.img'))).resolve()
    if direct_dns and disk.exists():
        print('Direct-dns preparation requires a new disposable disk path.', file=sys.stderr)
        return 2
    assets.mkdir(parents=True, exist_ok=True)
    image = 'monkey-business-integ'
    subprocess.run(['sh', str(ROOT / 'scripts/docker-image.sh'), image, 'Dockerfile.integ'], cwd=ROOT, check=True, timeout=240)
    docker_run(['-v', str(assets) + ':/assets', image, 'timeout', '10', 'sh', '-ec',
                'test "$(uname -m)" = aarch64; cp /usr/local/bin/xray /usr/local/bin/hysteria /assets/'],
               timeout=15)
    fixtures = prepare_direct_dns(assets, image) if direct_dns else prepare_relay_fixture(assets)
    hashes = {name: hashlib.sha256((assets / name).read_bytes()).hexdigest()
              for name in ['xray', 'hysteria', 'geoip-native.dat', 'geosite-native.dat', *fixtures]}
    (assets / 'asset-sha256.json').write_text(json.dumps(hashes, indent=2) + '\n')
    if not disk.exists():
        name = 'openwrt-25.12.4-armsr-armv8-generic-ext4-combined.img.gz'
        if direct_dns:
            name = 'openwrt-25.12.4-armsr-armv8-generic-ext4-combined-efi.img.gz'
        base = 'https://downloads.openwrt.org/releases/25.12.4/targets/armsr/armv8/'
        for filename in ['sha256sums', name]:
            docker_run(['-v', str(assets) + ':/assets', image, 'timeout', '95',
                        'curl', '--disable', '-fsSL', '--proto', '=https', '--max-time', '90',
                        '--max-filesize', '134217728', '-o', '/assets/' + filename, base + filename],
                       timeout=100)
        expected = [line.split()[0] for line in (assets / 'sha256sums').read_text().splitlines() if line.split()[-1].lstrip('*') == name]
        archive = assets / name
        if len(expected) != 1 or hashlib.sha256(archive.read_bytes()).hexdigest() != expected[0]:
            raise RuntimeError('Official image SHA256 mismatch')
        disk.parent.mkdir(parents=True, exist_ok=True)
        with gzip.open(archive, 'rb') as source, disk.open('xb') as target:
            shutil.copyfileobj(source, target)
    print('Prepared synthetic assets. Disk is always opened with snapshot=on: ' + str(disk))
    return 0


def interrupted(_signum, _frame):
    raise KeyboardInterrupt


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, interrupted)
    sys.exit(main())
