"""Finder's view settings for this mounted volume only."""
from pathlib import Path
import sys
from ds_store import DSStore
from mac_alias import Alias

volume = Path(sys.argv[1])
assert volume.is_mount() and (volume / 'Applications').readlink() == Path('/Applications')
positions = {'wtftokens.app': (166, 219), 'Applications': (494, 219), 'Beta Guide.rtf': (108, 401)}
store = volume / '.DS_Store'
if '--verify' in sys.argv:
    with DSStore.open(str(store), 'r') as db:
        for name, point in positions.items():
            assert db[name]['Iloc'] == point
        bg = Alias.from_bytes(db['.']['icvp']['backgroundImageAlias'])
        assert bg.target.posix_path == '/.background/install.tiff'
        assert db['.']['bwsp']['ShowToolbar'] is False
    print('Verified Finder layout and background reference')
else:
    bg = Alias.for_file(str(volume / '.background/install.tiff'))
    bg.volume.posix_path = b'/Volumes/wtftokens'
    with DSStore.open(str(store), 'w+') as db:
        db['.']['bwsp'] = dict(WindowBounds='{{180, 160}, {660, 496}}', ShowToolbar=False,
                               ShowStatusBar=False, ShowPathbar=False, ShowSidebar=False,
                               ContainerShowSidebar=False, ShowTabView=False)
        db['.']['vSrn'] = ('long', 1)
        db['.']['icvl'] = ('type', b'icnv')
        db['.']['icvp'] = dict(viewOptionsVersion=1, backgroundType=2,
                               backgroundImageAlias=bg.to_bytes(), gridOffsetX=0.0,
                               gridOffsetY=0.0, gridSpacing=100.0, arrangeBy='none',
                               textSize=14.0, iconSize=112.0, labelOnBottom=True,
                               showIconPreview=True, showItemInfo=False, scrollPositionX=0.0,
                               scrollPositionY=0.0)
        for name, point in positions.items():
            db[name]['Iloc'] = point
