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
    assert 'assets/analine/blockstates/creative_tx.json' in names
    assert 'assets/analine/blockstates/creative_rx.json' in names
    assert 'assets/analine/blockstates/creative_trx.json' in names
    assert 'assets/analine/blockstates/repeater.json' in names
    assert 'assets/analine/blockstates/classic_rx_ar7.json' in names
    assert 'assets/analine/blockstates/classic_tx_at4b.json' in names
    assert 'assets/analine/blockstates/classic_trx_ax101.json' in names
    assert 'radiopacks/basic/radiopack.meta.json' in names
    assert 'radiopacks/basic/data/analine/radios/creative_trx.json' in names
    for asset in (
        'assets/analine/models/block/creative_tx.json',
        'assets/analine/models/block/creative_tx_lower.json',
        'assets/analine/models/block/creative_tx_upper.json',
        'assets/analine/models/block/creative_rx.json',
        'assets/analine/models/block/repeater.json',
        'assets/analine/models/item/repeater.json',
        'assets/analine/textures/block/creative_tx_cabinet.png',
        'assets/analine/textures/block/creative_tx_front.png',
        'assets/analine/textures/block/creative_tx_interior.png',
        'assets/analine/textures/block/creative_rx.png',
    ):
        assert asset in names, asset
    for component in ('HostSettings', 'HostConfigScreen', 'radio/RadioBackend', 'radio/RadioFrontend'):
        assert f'org/analine/mc/{component}.class' in names
    assert ('org/analine/mc/MenuEntry.class' in names) == (loader == 'fabric')
    assert 'org/analine/mc/SignalTest.class' in names
    assert 'org/analine/mc/BridgeRuntime.class' in names
    assert 'org/analine/mc/radio/RadioBlocks.class' in names
    assert 'org/analine/mc/radio/RadioCreativeTabs.class' in names
    assert 'org/analine/mc/radio/RadioBlockEntity.class' in names
    assert 'org/analine/mc/radio/RadioDeviceScreen.class' in names
    assert 'org/analine/mc/radio/RepeaterChunkForcer.class' in names
    assert 'org/analine/mc/radio/WorldRadioAudio.class' in names
    assert 'org/analine/mc/radio/pack/RadioPackLoader.class' in names
    assert 'org/analine/mc/radio/pack/RadioPackRegistry.class' in names
    assert 'org/analine/bridge/AnaLineBridgeClient.class' in names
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
    meta = json.loads(raw) if loader == 'fabric' else tomllib.loads(raw)
    icon = meta['icon'] if loader == 'fabric' else meta['mods'][0]['logoFile']
    assert icon == 'assets/analine/icon.png'
    assert archive.read(icon) == (Path('src/main/resources') / icon).read_bytes()
    assert meta['license'] == 'AGPL-3.0-only (Code), All Rights Reserved (Assets)'
    for notice in ('LICENSE', 'LICENSE-ASSETS.txt', 'TRADEMARK.md', 'assets/analine/LICENSE'):
        source = Path('src/main/resources' if notice.startswith('assets/') else '..') / notice
        assert notice in names and archive.read(notice) == source.read_bytes(), notice
    if loader == 'fabric':
        assert meta['entrypoints']['modmenu'] == ['org.analine.mc.MenuEntry']
    if loader != 'fabric':
        assert meta['mods'][0]['modId'] == 'analine'
print(jar)
