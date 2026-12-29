"""Use a disposable, localhost-only server. Run from minecraft/."""
import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import threading

cli = argparse.ArgumentParser()
cli.add_argument('mc')
cli.add_argument('loader')
cli.add_argument('--accept-eula', required=True, action='store_true',
                 help='I agree to https://aka.ms/MinecraftEULA')
cli.add_argument('--forge-installer', type=Path, help='Official Forge installer JAR for 1.21.1')
args = cli.parse_args()
targets = json.loads(Path('targets.json').read_text())
if args.loader not in targets[args.mc]:
    cli.error('Unsupported loader')
run = Path('versions', args.mc, 'run', 'smoke-' + args.loader)
production = args.mc == '1.21.1' and args.loader == 'forge'
if production:
    if not args.forge_installer or not args.forge_installer.is_file():
        cli.error('Forge 1.21.1 requires --forge-installer pointing to the 52.0.28 installer')
    subprocess.run(['gradle', '--configure-on-demand', '-Ploom.platform=forge', ':1.21.1:build'], check=True)
    subprocess.run(['python3', 'verify.py', args.mc, args.loader], check=True)
run.mkdir(parents=True, exist_ok=False)
if production:
    subprocess.run(['java', '-jar', str(args.forge_installer.resolve()), '--installServer'], cwd=run, check=True)
    (run / 'mods').mkdir(exist_ok=True)
    shutil.copy2('versions/1.21.1/build/forge/libs/analine-1.21.1-forge-0.1.0.jar', run / 'mods')
(run / 'eula.txt').write_text('eula=true\n')
(run / 'server.properties').write_text('server-ip=127.0.0.1\nserver-port=0\nview-distance=3\nsimulation-distance=3\n')
cmd = ['gradle', '--no-daemon', '--configure-on-demand', '--console=plain',
       '-Ploom.platform=' + args.loader, '-Psmoke', ':' + args.mc + ':runServer']
if production:
    cmd = ['sh', 'run.sh', 'nogui']
env = os.environ.copy()
env['ANALINE_BRIDGE_ENABLED'] = 'false'
proc = subprocess.Popen(cmd, cwd=run if production else None, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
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
