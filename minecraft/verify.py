"""Inspect compiled mod archives. Requires Python 3.11+."""
import json
import sys
import tomllib
from pathlib import Path
from zipfile import ZipFile

mc, loader = sys.argv[1:]
metadata = {'fabric': 'fabric.mod.json', 'forge': 'META-INF/mods.toml',
            'neoforge': 'META-INF/neoforge.mods.toml'}
entry = {'fabric': 'FabricEntry', 'forge': 'ForgeEntry', 'neoforge': 'NeoForgeEntry'}
jar = Path(f'versions/{mc}/build/{loader}/libs/analine-{mc}-{loader}-0.1.0.jar')
with ZipFile(jar) as archive:
    names = set(archive.namelist())
    assert names.intersection(metadata.values()) == {metadata[loader]}
    assert 'assets/analine/blockstates/signal_test.json' in names
    assert 'org/analine/mc/SignalTest.class' in names
    for key, cls in entry.items():
        assert (f'org/analine/mc/{cls}.class' in names) == (key == loader)
    for name in names:
        if name.endswith('.class') and name.startswith('org/analine/'):
            major = int.from_bytes(archive.read(name)[6:8], 'big')
            assert major == (61 if mc == '1.20.1' else 65), name
        if name.endswith(('.json', '.mcmeta')):
            json.loads(archive.read(name))
    raw = archive.read(metadata[loader]).decode()
    assert mc in raw and '${' not in raw
    if loader != 'fabric':
        assert tomllib.loads(raw)['mods'][0]['modId'] == 'analine'
print(jar)
