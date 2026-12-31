"""Build and discard an unsigned Direct ZIP from a trusted, reviewed Git revision."""

import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
OVERLAY = 'Config/Distribution/DirectRehearsal.xcconfig'
NOTICES = ('LICENSE', 'THIRD_PARTY_NOTICES.md', 'BRANDING.md')
PRIVACY = 'Thoroughly/Resources/PrivacyInfo.xcprivacy'
CATALOG = 'Packages/ThoroughlyCore/Sources/ThoroughlyCore/Plugins/builtin/catalog.json'
PROMPTS = 'Packages/ThoroughlyCore/Sources/ThoroughlyCore/Intelligence/Prompts/v1.json'
IDENTIFIER = 'com.prgrnnr.Thoroughly'
CORE = 'ThoroughlyCore_ThoroughlyCore.bundle/Contents/'
RESOURCES = 'Contents/Resources/'
BINARY = 'Contents/MacOS/Thoroughly'
ARCHS = {'arm64', 'x86_64'}
# Also apply to Swift package dependencies, independent of scheme defaults.
COVERAGE_OFF = ('ENABLE_CODE_COVERAGE=NO', 'CLANG_COVERAGE_MAPPING=NO')
ENV = dict(PATH='/usr/bin:/bin:/usr/sbin:/sbin', LC_ALL='C', HOME=str(Path.home()),
           GIT_CONFIG_GLOBAL='/dev/null', GIT_CONFIG_NOSYSTEM='1', GIT_NO_REPLACE_OBJECTS='1',
           GIT_NO_LAZY_FETCH='1', GIT_ALLOW_PROTOCOL='', GIT_OPTIONAL_LOCKS='0')


class Blocked(Exception):
    """A fixed diagnostic, safe to display without build logs or paths."""


def require(condition, reason):
    if not condition:
        raise Blocked(reason)


def run(root, *args):
    result = subprocess.run(args, cwd=root, env=ENV, stdin=subprocess.DEVNULL,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    require(result.returncode == 0, Path(args[0]).name + ' failed')
    return result.stdout


def git(*args):
    return run(ROOT, '/usr/bin/git', *args)


def check_input(root, path, data):
    # Pin each directory and check the opened leaf. Never read through an alias or wait on a pipe.
    parts = path.split('/')
    require(root.is_absolute() and '..' not in root.parts and
            all(p not in ('', '.', '..') for p in parts), 'unsafe input')
    flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
    try:
        directory = os.open('/', flags | os.O_DIRECTORY)
        try:
            for part in (*root.parts[1:], *parts[:-1]):
                child = os.open(part, flags | os.O_DIRECTORY, dir_fd=directory)
                os.close(directory)
                directory = child
            expected = os.stat(parts[-1], dir_fd=directory, follow_symlinks=False)
            require(stat.S_ISREG(expected.st_mode), 'unsafe input')
            fd = os.open(parts[-1], flags, dir_fd=directory)
            with os.fdopen(fd, 'rb') as f:
                actual = os.fstat(fd)
                require(os.path.samestat(actual, expected) and stat.S_ISREG(actual.st_mode)
                        and actual.st_nlink == 1, 'unsafe input')
                require(f.read(len(data) + 1) == data, 'uncommitted release input')
        finally:
            os.close(directory)
    except OSError:
        raise Blocked('missing or unsafe input') from None


def snapshot(dest):
    # Export regular committed files only. No ignored overrides, hooks, or developer output.
    require(Path(git('rev-parse', '--show-toplevel').decode().strip()) == ROOT, 'wrong root')
    head = git('rev-parse', '--verify', 'HEAD^{commit}').strip().decode()
    inputs = ('Thoroughly', 'Thoroughly.xcodeproj', 'Config', 'Packages/ThoroughlyCore',
              'Thoroughly.xctestplan', 'Fixture.xctestplan', *NOTICES, 'Scripts/direct_release.py')
    entries = git('ls-tree', '-r', '-z', head, '--', *inputs).split(b'\0')[:-1]
    required = {OVERLAY, CATALOG, PROMPTS, PRIVACY, *NOTICES, 'Scripts/direct_release.py',
                'Config/Info.plist', 'Packages/ThoroughlyCore/Package.swift',
                'Thoroughly.xcodeproj/project.pbxproj'}
    require(required.issubset(entry.split(b'\t', 1)[1].decode() for entry in entries),
            'missing committed rehearsal inputs')
    for entry in entries:
        meta, name = entry.split(b'\t', 1)
        mode, kind, oid = meta.split()
        path = name.decode()
        require(mode == b'100644' and kind == b'blob', 'unsafe input')
        require(not path.casefold().startswith('config/local'), 'local override')
        data = git('cat-file', 'blob', oid.decode())
        check_input(ROOT, path, data)
        out = dest / path
        out.parent.mkdir(parents=True, exist_ok=True)
        with out.open('xb') as f:
            f.write(data)
    require(Path(__file__).absolute() == ROOT / 'Scripts/direct_release.py', 'unexpected script path')
    return head


def settings(values):
    expected = dict(CONFIGURATION='Release', PRODUCT_BUNDLE_IDENTIFIER=IDENTIFIER,
                    MACOSX_DEPLOYMENT_TARGET='14.0', ENABLE_HARDENED_RUNTIME='YES',
                    ENABLE_APP_SANDBOX='NO', ONLY_ACTIVE_ARCH='NO', CODE_SIGN_STYLE='Manual',
                    CODE_SIGNING_ALLOWED='NO', CODE_SIGNING_REQUIRED='NO',
                    CODE_SIGN_INJECT_BASE_ENTITLEMENTS='NO',
                    ENABLE_CODE_COVERAGE='NO', CLANG_COVERAGE_MAPPING='NO')
    require(all(values.get(k) == v for k, v in expected.items()), 'wrong Direct settings')
    for key in ('CODE_SIGN_IDENTITY', 'EXPANDED_CODE_SIGN_IDENTITY', 'DEVELOPMENT_TEAM',
                'CODE_SIGN_ENTITLEMENTS', 'PROVISIONING_PROFILE', 'PROVISIONING_PROFILE_SPECIFIER',
                'OTHER_CODE_SIGN_FLAGS', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS'):
        require(not values.get(key), 'unexpected signing or compilation setting')
    flags = values['OTHER_LDFLAGS'].split()
    require(set(values['ARCHS'].split()) == ARCHS and '-Wl,-no_adhoc_codesign' in flags
            and not any('-adhoc_codesign' in flag for flag in flags), 'unsafe linker settings')


def build(source, derived):
    cmd = ('/usr/bin/xcodebuild', '-project', 'Thoroughly.xcodeproj', '-scheme', 'Thoroughly',
           '-configuration', 'Release', '-destination', 'generic/platform=macOS',
           '-derivedDataPath', str(derived), '-xcconfig', OVERLAY,
           '-disableAutomaticPackageResolution', '-skipPackageUpdates', *COVERAGE_OFF)
    target, = json.loads(run(source, *cmd, '-showBuildSettings', '-json'))
    require(target['target'] == 'Thoroughly', 'wrong target')
    settings(target['buildSettings'])
    output = run(source, *cmd, 'build')
    require(b'** BUILD SUCCEEDED **' in output and not re.search(rb'^CodeSign ', output, re.M),
            'unexpected build result')
    return derived / 'Build/Products/Release/Thoroughly.app'


def privacy(raw, approved):
    require(raw == approved, 'privacy manifest differs from source')
    require(raw == {
        'NSPrivacyTracking': False,
        'NSPrivacyTrackingDomains': [],
        'NSPrivacyCollectedDataTypes': [],
        'NSPrivacyAccessedAPITypes': [
            {'NSPrivacyAccessedAPIType': 'NSPrivacyAccessedAPICategory' + category,
             'NSPrivacyAccessedAPITypeReasons': reasons}
            for category, reasons in [('UserDefaults', ['CA92.1']),
                                      ('FileTimestamp', ['DDA9.1', 'C617.1', '3B52.1']),
                                      ('DiskSpace', ['85F4.1'])]
        ]
    } and raw['NSPrivacyTracking'] is False, 'privacy declaration needs review')


def executable(app):
    path = str(app / BINARY)
    require(set(run(app, '/usr/bin/lipo', '-archs', path).decode().split()) == ARCHS,
            'missing or unexpected architecture')
    for arch in ARCHS:
        commands = run(app, '/usr/bin/otool', '-arch', arch, '-l', path)
        require(b'__llvm_prf' not in commands and b'__llvm_cov' not in commands,
                'unexpected LLVM profiling instrumentation')
        require(b'LC_CODE_SIGNATURE' not in commands and b'LC_BUILD_VERSION' in commands
                and re.findall(rb'\bminos (\S+)', commands) == [b'14.0'], 'signature or OS mismatch')


def inventory(app, with_notices):
    names = {'Contents/Info.plist', 'Contents/PkgInfo', BINARY}
    names.update(RESOURCES + name for name in (
        'AppIcon.icns', 'Assets.car', 'en.lproj/Localizable.strings', 'PrivacyInfo.xcprivacy',
        'en.lproj/Localizable.stringsdict',
        CORE + 'Info.plist', CORE + 'Resources/builtin/catalog.json', CORE + 'Resources/Prompts/v1.json'))
    if with_notices:
        names.update(RESOURCES + 'Notices/' + name for name in NOTICES)
    dirs = {str(p) for name in names for p in Path(name).parents}
    require(stat.S_ISDIR(app.lstat().st_mode), 'invalid bundle')
    found = {}
    for directory, children, files in os.walk(app, followlinks=False, onerror=fail_walk):
        for child in children + files:
            path = Path(directory) / child
            name = str(path.relative_to(app))
            info = path.lstat()
            if stat.S_ISDIR(info.st_mode):
                require(name in dirs, 'unexpected directory')
                continue
            require(name in names and stat.S_ISREG(info.st_mode) and info.st_nlink == 1
                    and (info.st_mode & 0o100 if name == BINARY else not info.st_mode & 0o111)
                    and not info.st_mode & 0o7000
                    and info.st_size > 0, 'unexpected file or mode')
            found[name] = path.read_bytes()
    require(found.keys() == names, 'missing resource')
    return found


def fail_walk(error):
    raise error


def check_metadata(files, source):
    markers = [b'/Users/', b'/private/tmp/', b'/var/folders/', b'-----BEGIN PRIVATE KEY',
               b'-----BEGIN RSA PRIVATE KEY', b'-----BEGIN EC PRIVATE KEY',
               b'-----BEGIN OPENSSH PRIVATE KEY', b'Apple Development:', str(ROOT).encode(),
               str(source).encode(), str(Path.home()).encode()]
    for name, data in files.items():
        if name == BINARY:
            # InspectionCopy checks this exact directory prefix. Never exempt a child path.
            data = data.replace(b'\0/private/var/folders/\0', b'\0')
        require(not any(marker in data for marker in markers), 'private metadata in package')


def verify(app, source):
    files = inventory(app, True)
    executable(app)
    assets = json.loads(run(app, '/usr/bin/xcrun', 'assetutil', '--info',
                            str(app / RESOURCES / 'Assets.car')))
    icons = [(x['PixelWidth'], x['PixelHeight'], x['Scale']) for x in assets
             if x.get('Name') == 'AppIcon' and 'PixelWidth' in x]
    require(sorted(icons) == sorted((n * scale, n * scale, scale)
                                    for n in (16, 32, 128, 256, 512) for scale in (1, 2)),
            'app icon coverage')
    info = plistlib.loads(files['Contents/Info.plist'])
    expected = plistlib.loads((source / 'Config/Info.plist').read_bytes())
    version = info['CFBundleShortVersionString']
    require(info['CFBundleIdentifier'] == IDENTIFIER and info['CFBundleExecutable'] == 'Thoroughly'
            and info['CFBundlePackageType'] == 'APPL' and info['LSMinimumSystemVersion'] == '14.0'
            and info['CFBundleIconFile'] == 'AppIcon' and info['CFBundleIconName'] == 'AppIcon'
            and version == expected['CFBundleShortVersionString']
            and re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version)
            and info['CFBundleVersion'] == expected['CFBundleVersion']
            and re.fullmatch(r'[1-9][0-9]*', info['CFBundleVersion']), 'incorrect app metadata')
    privacy(plistlib.loads(files[RESOURCES + 'PrivacyInfo.xcprivacy']),
            plistlib.loads((source / PRIVACY).read_bytes()))
    require(files[RESOURCES + CORE + 'Resources/builtin/catalog.json'] ==
            (source / CATALOG).read_bytes(), 'catalog drift')
    require(files[RESOURCES + CORE + 'Resources/Prompts/v1.json'] ==
            (source / PROMPTS).read_bytes(), 'prompt drift')
    for name in NOTICES:
        require(files[RESOURCES + 'Notices/' + name] == (source / name).read_bytes(), 'notice drift')
    check_metadata(files, source)
    return version, files


def rehearse(root):
    source = root / 'Source'
    source.mkdir()
    head = snapshot(source)
    app = build(source, root / 'Build')
    inventory(app, False)
    executable(app)
    # Remove local symbols and their absolute paths before staging any notices or ZIP.
    run(app, '/usr/bin/strip', '-S', '-x', str(app / BINARY))
    notices = app / RESOURCES / 'Notices'
    notices.mkdir()
    for name in NOTICES:
        with (notices / name).open('xb') as f:
            f.write((source / name).read_bytes())
    version, payload = verify(app, source)
    archive = root / ('Thoroughly-' + version + '-UNSIGNED-REHEARSAL.zip')
    # This writer is for unsigned inspection only. A signed bundle needs a new packaging pass.
    with zipfile.ZipFile(archive, 'x') as z:
        for name, data in sorted(payload.items()):
            entry = zipfile.ZipInfo('Thoroughly.app/' + name)
            entry.external_attr = (0o100755 if name == BINARY else 0o100644) << 16
            z.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)
    unpacked = root / 'Extracted'
    run(root, '/usr/bin/ditto', '-x', '-k', str(archive), str(unpacked))
    require(list(unpacked.iterdir()) == [unpacked / 'Thoroughly.app'] and
            verify(unpacked / 'Thoroughly.app', source) == (version, payload), 'ZIP mismatch')
    require(git('rev-parse', 'HEAD').strip().decode() == head, 'revision moved')
    return dict(version=version, files=len(payload), architectures=sorted(ARCHS),
                unsigned_rehearsal_sha256=hashlib.sha256(archive.read_bytes()).hexdigest(),
                distribution_ready=False)


def main():
    require(sys.flags.isolated and len(sys.argv) == 1 and os.getuid() == os.geteuid() != 0,
            'run with python3 -I as an ordinary user and no arguments')
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='DirectCheck-', dir='/private/tmp') as folder:
        report = rehearse(Path(folder))
    print(json.dumps(report, sort_keys=True))


if __name__ == '__main__':
    try:
        main()
    except Blocked as error:
        sys.exit('Blocked: ' + str(error))
    except Exception:
        sys.exit('Blocked: unexpected input, tool or storage failure')
