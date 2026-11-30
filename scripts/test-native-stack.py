#!/usr/bin/env python3
"""Run the native fixture, asset HTTP server and VM under one bounded owner."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import os
import re
from pathlib import Path
import signal
import subprocess
import sys
import tarfile
import threading
import uuid

ROOT = Path(__file__).resolve().parent.parent


def main():
    case = os.environ.get('MB_TEST_CASE', 'all')
    if case not in ['all', 'apply', 'guard', 'direct-dns']:
        return 2
    direct_dns = case == 'direct-dns'
    assets = Path(os.environ.get('MB_TEST_ASSETS', '/private/tmp/mb-cgroup-vm/assets')).resolve()
    disk = os.environ.get('MB_TEST_DISK')
    ready = disk and Path(disk).is_file() and assets.is_dir()
    dns_assets = ['dns-fixture', 'dns-ca.pem', 'dns-key.pem']
    if not ready or (direct_dns and (not os.environ.get('MB_TEST_ASSETS')
                                     or not all((assets / name).is_file() for name in dns_assets))):
        print('Prepared disposable MB_TEST_DISK and MB_TEST_ASSETS required.', file=sys.stderr)
        return 2
    with tarfile.open(assets / 'project.tgz', 'w:gz') as bundle:
        for directory in ['src', 'root/usr/share/monkey-business', 'test/native', 'root/etc/init.d', 'scripts/firewall']:
            bundle.add(ROOT / directory, arcname='mb-native/' + directory)
        if direct_dns:
            plugin = 'root/usr/share/rpcd/ucode/monkey-business.uc'
            bundle.add(ROOT / plugin, arcname='mb-native/' + plugin)
    (assets / 'guest.sh').write_text('export MB_TEST_CASE=' + case + '\n' + (ROOT / 'test/native/guest.sh').read_text())
    class Assets(SimpleHTTPRequestHandler):
        def do_GET(self):
            if self.path.startswith('/openwrt/'):
                relative = self.path[len('/openwrt/'):]
                if not re.fullmatch(r'releases/25\.12\.4/[A-Za-z0-9/._~-]+', relative) or '..' in relative:
                    self.send_error(400)
                    return
                cached = assets / 'openwrt' / relative
                cached.parent.mkdir(parents=True, exist_ok=True)
                if not cached.is_file():
                    name = 'mb-native-apk-' + uuid.uuid4().hex[:12]
                    temporary = cached.with_name(cached.name + '.' + name)
                    try:
                        subprocess.run(['docker', 'run', '--rm', '--name', name, '--label', 'monkey-business.check=1',
                                        '-v', str(assets) + ':/assets', 'monkey-business-integ',
                                        'timeout', '28', 'curl', '--disable', '-fsSL', '--proto', '=https',
                                        '--proto-redir', '=https', '--max-time', '25',
                                        '--max-filesize', '33554432', '-o', '/assets/' + str(temporary.relative_to(assets)),
                                        'https://downloads.openwrt.org/' + relative], check=True, timeout=32)
                        temporary.replace(cached)
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                        self.send_error(502)
                        return
                    finally:
                        subprocess.run(['docker', 'rm', '-f', name], stdout=subprocess.DEVNULL,
                                       stderr=subprocess.DEVNULL, timeout=8)
                        temporary.unlink(missing_ok=True)
            super().do_GET()

    server = ThreadingHTTPServer(('127.0.0.1', 18981), partial(Assets, directory=str(assets)))
    # Wait for the bounded APK handlers to finish their own Docker cleanup.
    server.daemon_threads = False
    threading.Thread(target=server.serve_forever, daemon=True).start()
    name = 'mb-native-' + uuid.uuid4().hex[:12]
    fixture = None
    vm = None
    try:
        if not direct_dns:
            fixture = subprocess.Popen(['docker', 'run', '--rm', '--name', name, '--label', 'monkey-business.check=1',
                                        '-v', str(ROOT) + ':/w:ro', '-v', str(assets) + ':/assets',
                                        '-p', '127.0.0.1:14443:14443/udp', '-p', '127.0.0.1:14080:14080', 'monkey-business-integ',
                                        'timeout', '355', 'python3', '/w/test/native/endpoints.py'])
        env = dict(os.environ, MB_TEST_VM_TIMEOUT='330', MB_TEST_GUEST_COMMAND=(
            'ip link set eth0 nomaster; ip addr flush dev eth0; ip addr add 10.0.2.15/24 dev eth0; '
            'ip link set eth0 up; ip route replace default via 10.0.2.2; '
            'wget -q -T 10 -O /tmp/mb-native-guest.sh http://10.0.2.2:18981/guest.sh && sh /tmp/mb-native-guest.sh'))
        vm = subprocess.Popen([sys.executable, str(ROOT / 'scripts/test-native-vm.py')], env=env)
        return vm.wait(timeout=345)
    finally:
        if vm is not None and vm.poll() is None:
            vm.send_signal(signal.SIGINT)
            try:
                vm.wait(timeout=8)
            except subprocess.TimeoutExpired:
                vm.kill()
                vm.wait(timeout=3)
        if fixture is not None:
            subprocess.run(['docker', 'rm', '-f', name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
            fixture.wait(timeout=8)
        server.shutdown()
        server.server_close()


def interrupted(_signum, _frame):
    raise KeyboardInterrupt


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, interrupted)
    sys.exit(main())
