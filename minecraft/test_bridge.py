"""Build Rust BridgeServer, compile Java SDK (Java 17 & 21), and run live E2E tests."""
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time


def pick_free_port_pair() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(('127.0.0.1', 0))
        return s.getsockname()[1]


def main() -> None:
    mc_dir = Path(__file__).resolve().parent
    repo_root = mc_dir.parent
    rust_dir = repo_root / 'Server' / 'BridgeServer'
    sdk_dir = mc_dir / 'src' / 'main' / 'java' / 'org' / 'analine' / 'bridge'
    test_src = mc_dir / 'bridge-test' / 'BridgeEndToEndTest.java'

    # 1. Build Rust BridgeServer and run Rust unit/integration tests
    subprocess.run(['cargo', 'test'], cwd=rust_dir, check=True)
    subprocess.run(['cargo', 'build'], cwd=rust_dir, check=True)
    exe = 'analine-bridge-server.exe' if os.name == 'nt' else 'analine-bridge-server'
    server_bin = rust_dir / 'target' / 'debug' / exe
    assert server_bin.is_file(), f'Missing binary: {server_bin}'

    sdk_files = sorted(str(p) for p in sdk_dir.glob('*.java'))
    assert sdk_files, 'No Java SDK files found'

    with tempfile.TemporaryDirectory(prefix='analine-bridge-e2e-') as tmp:
        tmp_path = Path(tmp)
        classes_17 = tmp_path / 'classes17'
        classes_21 = tmp_path / 'classes21'
        classes_17.mkdir()
        classes_21.mkdir()

        # 2. Verify Java 17 (MC 1.20.1) and Java 21 (MC 1.21.1) compilation
        subprocess.run(['javac', '--release', '17', '-d', str(classes_17), *sdk_files, str(test_src)], check=True)
        subprocess.run(['javac', '--release', '17', '-d', str(classes_17),
                        str(sdk_dir.parent / 'mc' / 'HostSettings.java'),
                        str(test_src.parent / 'HostSettingsTest.java')], check=True)
        with tempfile.TemporaryDirectory() as work:
            subprocess.run(['java', '-cp', str(classes_17), 'org.analine.mc.HostSettingsTest'], cwd=work, check=True)
        subprocess.run(['javac', '--release', '21', '-d', str(classes_21), *sdk_files], check=True)

        # Verify classfile major versions (61 = Java 17, 65 = Java 21)
        for cls in classes_17.rglob('*.class'):
            major = int.from_bytes(cls.read_bytes()[6:8], 'big')
            assert major == 61, f'Expected Java 17 bytecode (61), got {major} in {cls}'
        for cls in classes_21.rglob('*.class'):
            major = int.from_bytes(cls.read_bytes()[6:8], 'big')
            assert major == 65, f'Expected Java 21 bytecode (65), got {major} in {cls}'

        # 3. Launch live Rust BridgeServer and execute Java SDK E2E suite
        port = pick_free_port_pair()
        token = 'phase1-e2e-token'
        proc = subprocess.Popen(
            [
                str(server_bin),
                '--bind', '127.0.0.1',
                '--port', str(port),
                '--auth-token', token,
                '--heartbeat-interval-ms', '400',
                '--heartbeat-timeout-ms', '1200',
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
        )
        try:
            time.sleep(0.3)
            ws_url = f'ws://127.0.0.1:{port}/ws'
            subprocess.run(
                ['java', '-cp', str(classes_17), 'BridgeEndToEndTest', ws_url, token, str(server_bin), str(port)],
                check=True,
            )
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()


if __name__ == '__main__':
    main()
