"""Use a disposable, localhost-only Loom server. Run from minecraft/."""
import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import threading

cli = argparse.ArgumentParser()
cli.add_argument('mc')
cli.add_argument('loader')
cli.add_argument('--accept-eula', required=True, action='store_true',
                 help='I agree to https://aka.ms/MinecraftEULA')
args = cli.parse_args()
targets = json.loads(Path('targets.json').read_text())
if args.loader not in targets[args.mc]:
    cli.error('Unsupported loader')
run = Path('versions', args.mc, 'run', 'smoke-' + args.loader)
run.mkdir(parents=True, exist_ok=False)
(run / 'eula.txt').write_text('eula=true\n')
(run / 'server.properties').write_text('server-ip=127.0.0.1\nserver-port=0\nlevel-type=minecraft:flat\nview-distance=3\nsimulation-distance=3\n')
cmd = ['gradle', '--no-daemon', '--configure-on-demand', '--console=plain',
       '-Ploom.platform=' + args.loader, '-Psmoke', ':' + args.mc + ':runServer']
proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT, text=True, start_new_session=True)
timer = threading.Timer(1200, lambda: os.killpg(proc.pid, signal.SIGTERM))
timer.start()
started = passed = False
try:
    for line in proc.stdout:
        print(line, end='', flush=True)
        if 'Done (' in line and not started:
            started = True
            proc.stdin.write('setblock ~ 90 ~ analine:signal_test\n'
                             'execute if block ~ 90 ~ analine:signal_test run say ANALINE_OK\nstop\n')
            proc.stdin.flush()
        if started and '[Server] ANALINE_OK' in line:
            passed = True
    if proc.wait() or not passed:
        raise SystemExit('Server smoke test failed')
finally:
    timer.cancel()
