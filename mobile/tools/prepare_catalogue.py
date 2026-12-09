"""Stage the app's bundled catalogue resources: achievement packs, hubs and
totals, plus the Xbox 360 gamerpic catalog.

From Android 0.8.0 / iOS 0.14.0 the apps ship no event data. Event templates and recipes come only
from the signed per-title catalog (Achievement-Labs/achievement-labs-catalog, mobile/v2), which the
apps verify and download on demand. This script refuses to stage anything else, so event data
cannot slip back into an app bundle. The gamerpic catalog is profile-picture data, not event data.
"""
import json
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'catalog'
OUTPUT = ROOT / 'mobile/Catalogue'
FILES = ('achievement-packs.json', 'achievement-hubs.json', 'achievement-totals.json', 'gamerpic-catalog.json')


def prepare():
    if OUTPUT.exists():
        shutil.rmtree(OUTPUT)
    OUTPUT.mkdir(parents=True)
    for name in FILES:
        data = (SOURCE / name).read_bytes()
        json.loads(data.decode('utf-8'))  # fail the build on a malformed resource
        (OUTPUT / name).write_bytes(data)
    staged = sorted(p.name for p in OUTPUT.iterdir())
    assert staged == sorted(FILES), f'unexpected catalogue resources: {staged}'
    size = sum((OUTPUT / name).stat().st_size for name in FILES)
    print(json.dumps({'resources': staged, 'bytes': size, 'eventData': 'signed catalog (mobile/v2), downloaded on demand'}, indent=2))


if __name__ == '__main__':
    prepare()
