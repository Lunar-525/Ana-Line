"""Create five ANA-LINE instances while Prism is closed."""
import argparse
import json
import hashlib
from urllib.request import urlopen
from pathlib import Path
import shutil
import tempfile

HERE = Path(__file__).resolve().parent
UID = {'fabric': 'net.fabricmc.fabric-loader', 'forge': 'net.minecraftforge',
       'neoforge': 'net.neoforged'}
GROUP = 'ANA-LINE WIP'


def fabric_api(mc):
    spec = json.loads((HERE / 'fabric-api.json').read_text())[mc]
    version = spec['version']
    filename = f'fabric-api-{version}.jar'
    url = f'https://maven.fabricmc.net/net/fabricmc/fabric-api/fabric-api/{version}/{filename}'
    with urlopen(url, timeout=60) as response:
        payload = response.read()
    if hashlib.sha256(payload).hexdigest() != spec['sha256']:
        raise ValueError(f'Checksum mismatch for {filename}')
    return filename, payload


def install(root, jars):
    instances = root / 'instances'
    instances.mkdir(parents=True, exist_ok=True)
    groups = root / 'instgroups.json'
    if not groups.exists() and (instances / groups.name).exists():
        groups = instances / groups.name
    data = json.loads(groups.read_text('utf8')) if groups.exists() else {
        'formatVersion': '1', 'groups': {}}
    if str(data['formatVersion']) != '1':
        raise ValueError('Unknown Prism group format')
    ids = data['groups'].setdefault(GROUP, {'hidden': False, 'instances': []})['instances']
    targets = json.loads((HERE / 'targets.json').read_text())
    plan = []
    for mc, loaders in targets.items():
        for loader, version in loaders.items():
            folder = instances / f'analine-{mc}-{loader}'
            pack = {'formatVersion': 1, 'components': [
                {'uid': 'net.minecraft', 'version': mc, 'important': True},
                {'uid': UID[loader], 'version': version, 'important': True}]}
            if folder.exists():
                if not (folder / '.analine-wip').is_file():
                    raise FileExistsError(f'Unmanaged instance: {folder}')
                saved = json.loads((folder / 'mmc-pack.json').read_text())
                versions = {c['uid']: c.get('version') for c in saved['components']}
                if any(versions.get(c['uid']) != c['version'] for c in pack['components']):
                    raise ValueError(f'Modified instance: {folder}')
            jar = jars / f'analine-{mc}-{loader}-0.1.0.jar' if jars else None
            if jar and not jar.is_file():
                raise FileNotFoundError(jar)
            plan.append((folder, pack, jar, f'ANA-LINE {mc} {loader}'))
    apis = {mc: fabric_api(mc) for mc in targets} if jars else {}
    for folder, pack, jar, name in plan:
        if not folder.exists():
            folder.mkdir()
            (folder / 'instance.cfg').write_text(f'[General]\nInstanceType=OneSix\nname={name}\n')
            (folder / 'mmc-pack.json').write_text(json.dumps(pack, indent=2))
            (folder / '.analine-wip').touch()
        mods = folder / '.minecraft' / 'mods'
        mods.mkdir(parents=True, exist_ok=True)
        if jar:
            if folder.name.endswith('-fabric'):
                filename, payload = apis[pack['components'][0]['version']]
                (mods / filename).write_bytes(payload)
            shutil.copy2(jar, mods / jar.name)
        if folder.name not in ids:
            ids.append(folder.name)
    if groups.exists() and not groups.with_suffix('.json.pre-analine').exists():
        shutil.copy2(groups, groups.with_suffix('.json.pre-analine'))
    with tempfile.NamedTemporaryFile(mode='w', dir=groups.parent, delete=False) as tmp:
        json.dump(data, tmp, indent=2)
    Path(tmp.name).replace(groups)
    print(GROUP, len(plan), groups)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('root', type=Path, help='Prism data directory')
    cli.add_argument('--jars', type=Path, help='Directory containing the five release jars')
    args = cli.parse_args()
    install(args.root, args.jars)
