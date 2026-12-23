"""Check a source Resources/ or extracted Universal .app without Apple tools."""
import plistlib
from pathlib import Path
import sys


def check(app, version):
    with (app / 'Info.plist').open('rb') as f:
        info = plistlib.load(f)
    for key, expected in {
        'CFBundleIdentifier': 'com.macrohardtodo.ios6', 'CFBundleExecutable': 'MacroHardTodo',
        'CFBundleVersion': version, 'CFBundleShortVersionString': version,
        'MinimumOSVersion': '6.0', 'UIDeviceFamily': [1, 2], 'UIPrerenderedIcon': False,
    }.items():
        if info.get(key) != expected:
            raise ValueError('Unexpected ' + key)
    icons = {'Icon' + suffix + scale + '.png' for suffix in ('', '-72', '-Small', '-Small-50')
             for scale in ('', '@2x')}
    if not icons.issubset(info['CFBundleIconFiles']):
        raise ValueError('Incomplete CFBundleIconFiles')
    required = icons | {'complete.wav', 'step-complete.wav', 'Default.png',
                        'Default@2x.png', 'Default-568h@2x.png'}
    for scale in ('', '@2x'):
        for orientation in ('Portrait', 'Landscape'):
            required.add('Default-' + orientation + scale + '~ipad.png')
        for name in ('DefaultAvatar', 'LeatherBar', 'LeatherTile', 'PaperRow', 'LinenTile',
                     'CheckOff', 'CheckOn', 'StarOff', 'StarOn'):
            required.add('MHT' + name + scale + '.png')
    for name in sorted(required):
        asset = app / name
        if not asset.is_file() or asset.is_symlink() or not asset.stat().st_size:
            raise ValueError('Missing or invalid resource: ' + name)
    print('Universal bundle metadata and %d resources verified' % len(required))


if __name__ == '__main__':
    check(Path(sys.argv[1]), sys.argv[2])
