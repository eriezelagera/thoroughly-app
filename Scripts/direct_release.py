"""Rehearse by default. Distribution stages require separate, explicit approval."""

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
SEAL = 'Contents/_CodeSignature/CodeResources'
TICKET = 'Contents/CodeResources'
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


def run(root, *args, data=b''):
    result = subprocess.run(args, cwd=root, env=ENV, input=data,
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
              'Thoroughly.xctestplan', 'Fixture.xctestplan', *NOTICES, 'Scripts/direct_release.py',
              'Scripts/generate_catalog.py', 'Plugins/builtin')
    entries = git('ls-tree', '-r', '-z', head, '--', *inputs).split(b'\0')[:-1]
    required = {OVERLAY, CATALOG, 'Scripts/generate_catalog.py', PROMPTS, PRIVACY, *NOTICES, 'Scripts/direct_release.py',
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
    run(dest, "/usr/bin/python3", "-I", "-B", "Scripts/generate_catalog.py", "--check")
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


def executable(app, signed=False):
    path = str(app / BINARY)
    require(set(run(app, '/usr/bin/lipo', '-archs', path).decode().split()) == ARCHS,
            'missing or unexpected architecture')
    for arch in ARCHS:
        commands = run(app, '/usr/bin/otool', '-arch', arch, '-l', path)
        require(b'__llvm_prf' not in commands and b'__llvm_cov' not in commands,
                'unexpected LLVM profiling instrumentation')
        require((b'LC_CODE_SIGNATURE' in commands) == signed and b'LC_BUILD_VERSION' in commands
                and re.findall(rb'\bminos (\S+)', commands) == [b'14.0'], 'signature or OS mismatch')


def check_mode(mode, *, directory=False, executable=False):
    require(not mode & 0o7022, 'unsafe bundle permissions')
    if directory:
        require(stat.S_ISDIR(mode) and mode & 0o500 == 0o500, 'invalid directory mode')
    else:
        require(stat.S_ISREG(mode) and mode & 0o400
                and (mode & 0o100 if executable else not mode & 0o111), 'invalid file mode')


def inventory(app, with_notices, signed=False, stapled=False):
    names = {'Contents/Info.plist', 'Contents/PkgInfo', BINARY}
    names.update(RESOURCES + name for name in (
        'AppIcon.icns', 'Assets.car', 'en.lproj/Localizable.strings', 'PrivacyInfo.xcprivacy',
        'en.lproj/Localizable.stringsdict',
        CORE + 'Info.plist', CORE + 'Resources/builtin/catalog.json', CORE + 'Resources/Prompts/v1.json'))
    if with_notices:
        names.update(RESOURCES + 'Notices/' + name for name in NOTICES)
    if signed:
        names.add(SEAL)
    if stapled:
        names.add(TICKET)
    dirs = {str(p) for name in names for p in Path(name).parents}
    check_mode(app.lstat().st_mode, directory=True)
    found = {}
    for directory, children, files in os.walk(app, followlinks=False, onerror=fail_walk):
        for child in children + files:
            path = Path(directory) / child
            name = str(path.relative_to(app))
            info = path.lstat()
            if stat.S_ISDIR(info.st_mode):
                check_mode(info.st_mode, directory=True)
                require(name in dirs, 'unexpected directory')
                continue
            check_mode(info.st_mode, executable=name == BINARY)
            require(name in names and info.st_nlink == 1 and info.st_size > 0, 'unexpected file or mode')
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


def verify(app, source, signed=False, stapled=False):
    files = inventory(app, True, signed, stapled)
    executable(app, signed)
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


def prepare(root, revision=None):
    source = root / 'Source'
    source.mkdir()
    head = snapshot(source)
    require(revision is None or head == revision, 'unexpected revision')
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
    return head, app, source, version, payload


def rehearse(root):
    head, app, source, version, payload = prepare(root)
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
    return dict(version=version, build=plistlib.loads(payload['Contents/Info.plist'])['CFBundleVersion'],
                revision=head, files=len(payload), architectures=sorted(ARCHS),
                unsigned_rehearsal_sha256=hashlib.sha256(archive.read_bytes()).hexdigest(),
                distribution_ready=False)


def clean_revision(revision):
    require(re.fullmatch(r'[0-9a-f]{64}', revision)
            and git('rev-parse', 'HEAD').decode().strip() == revision
            and not git('status', '--porcelain', '--untracked-files=all'), 'reviewed clean commit required')
    check_input(ROOT, 'Scripts/direct_release.py', git('show', revision + ':Scripts/direct_release.py'))


def signer(leaf, team):
    require(re.fullmatch(r'[A-F0-9]{40}', leaf) and re.fullmatch(r'[A-Z0-9]{10}', team),
            'expected full certificate fingerprint and team')
    return ('=anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists'
            ' and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
            f' and certificate leaf = H"{leaf}" and certificate leaf[subject.OU] = "{team}"'
            f' and identifier "{IDENTIFIER}"')


def certificates(output):
    import ssl
    # Compare certificate bytes, independent of PEM line wrapping.
    return [ssl.PEM_cert_to_DER_cert(pem.decode('ascii')) for pem in
            re.findall(rb'-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----', output, re.S)]


def certified_leaf(root, leaf, team):
    security = '/usr/bin/security'
    candidates = certificates(run(root, security, 'find-certificate', '-a', '-p',
                                  '-c', 'Developer ID Application:'))
    # The SHA-1 fingerprint is the macOS identity selector. Trust comes from
    # the validated chain, exact Apple system root and certificate extensions.
    matches = {c for c in candidates if hashlib.sha1(c).hexdigest().upper() == leaf}
    require(len(matches) == 1, 'selected certificate unavailable')
    cert, = matches
    chain = certificates(run(root, security, 'verify-cert', '-p', 'codeSign', '-L',
                             '-R', 'offline', '-P', '-c', '/dev/stdin', data=cert))
    roots = certificates(run(root, security, 'find-certificate', '-a', '-p', '-c', 'Apple Root CA',
                             '/System/Library/Keychains/SystemRootCertificates.keychain'))
    require(len(chain) == 3 and chain[0] == cert and chain[-1] in roots, 'unexpected certificate chain')
    x509 = ('/usr/bin/openssl', 'x509', '-inform', 'der', '-noout')
    subject = run(root, *x509, '-subject', '-nameopt', 'sep_multiline', data=cert)
    require(re.findall(rb'^[ \t]*OU=(.*)$', subject, re.M) == [team.encode()], 'certificate team mismatch')
    for der, oid in ((cert, '1.2.840.113635.100.6.1.13'), (chain[1], '1.2.840.113635.100.6.2.6')):
        details = run(root, *x509, '-text', data=der)
        require(re.search(rb'^[ \t]+' + re.escape(oid.encode()) + rb':', details, re.M),
                'missing Developer ID certificate marker')


def check_identity(root, leaf, team):
    signer(leaf, team)
    identities = run(root, '/usr/bin/security', 'find-identity', '-v', '-p', 'codesigning')
    pattern = rf'^\s*\d+\) {leaf} "Developer ID Application: .+ \({team}\)"\s*$'
    require(len(re.findall(pattern.encode(), identities, re.M)) == 1, 'valid identity unavailable')
    certified_leaf(root, leaf, team)


def signature(app, requirement, stapled):
    tool = '/usr/bin/codesign'
    run(app, tool, '--verify', '--strict', '--all-architectures', '-R', requirement, str(app))
    for arch in sorted(ARCHS):
        display = (tool, '--display', '--arch', arch)
        details = run(app, *display, '-vvv', str(app))
        require(re.search(rb'^CodeDirectory .*flags=0x10000\(runtime\)', details, re.M)
                and re.search(rb'^Timestamp=.+$', details, re.M)
                and b'Authority=Developer ID Application:' in details, 'invalid distribution signature')
        # codesign emits a diagnostic on stderr even for an empty entitlement set.
        result = subprocess.run([*display, '--entitlements', '-', str(app)], cwd=app, env=ENV,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        require(result.returncode == 0 and not result.stdout, 'unexpected entitlements or display error')
    if stapled:
        run(app, '/usr/bin/xcrun', 'stapler', 'validate', str(app))


def binding(revision, files):
    # Stapling may add only the ticket. Pin the entire signed executable and seal.
    hashes = {name: hashlib.sha256(data).hexdigest() for name, data in files.items() if name != TICKET}
    return hashlib.sha256(json.dumps([revision, hashes], sort_keys=True).encode()).hexdigest()


def check_zip(archive, files):
    expected = {'Thoroughly.app/' + name: data for name, data in files.items()}
    dirs = {str(p) + '/' for name in expected for p in Path(name).parents if p != Path('.')}
    with zipfile.ZipFile(archive) as z:
        seen = set()
        for entry in z.infolist():
            name = entry.filename
            mode = entry.external_attr >> 16
            require(name == entry.orig_filename and name not in seen, 'duplicate or unsafe ZIP member')
            seen.add(name)
            check_mode(mode, directory=entry.is_dir(), executable=name == 'Thoroughly.app/' + BINARY)
            if entry.is_dir():
                require(name in dirs and not entry.file_size, 'invalid ZIP directory')
            else:
                require(name in expected and entry.file_size == len(expected[name]) and z.read(entry) == expected[name],
                        'invalid ZIP payload')
        require(expected.keys() <= seen, 'incomplete ZIP')


def check_submission(app, files):
    # Compare the retained submission to the approved signed payload without
    # extracting a second copy. The ticket was added after submission.
    archive = app.parent / 'Submission.zip'
    info = archive.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == os.getuid(),
            'invalid submission archive')
    fd = os.open(archive, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as stream:
        require(os.path.samestat(info, os.fstat(fd)), 'submission archive changed')
        check_zip(stream, {k: v for k, v in files.items() if k != TICKET})


def package(stage, app, source, requirement, revision, expected, final):
    version, files = verify(app, source, True, final)
    require(binding(revision, files) == expected, 'signed handoff mismatch')
    if final:
        check_submission(app, files)
    signature(app, requirement, final)
    name = f'Thoroughly-{version}-macOS-universal.zip' if final else 'Submission.zip'
    archive = stage / name
    run(stage, '/usr/bin/ditto', '-c', '-k', '--keepParent', '--norsrc', str(app), str(archive))
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    check_zip(archive, files)
    with tempfile.TemporaryDirectory(dir=stage) as tmp:
        extracted = Path(tmp) / 'Thoroughly.app'
        run(stage, '/usr/bin/ditto', '-x', '-k', str(archive), tmp)
        require(list(Path(tmp).iterdir()) == [extracted]
                and verify(extracted, source, True, final) == (version, files), 'signed ZIP mismatch')
        signature(extracted, requirement, final)
    require(hashlib.sha256(archive.read_bytes()).hexdigest() == digest, 'archive changed')
    if final:
        with (stage / (name + '.sha256')).open('x') as f:
            f.write(f'{digest}  {name}\n')
    return dict(version=version, build=plistlib.loads(files['Contents/Info.plist'])['CFBundleVersion'],
                revision=revision, signed_payload=expected, zip_sha256=digest,
                stapled=final, distribution_ready=False)


def private_directory(folder, expected=None):
    info = folder.lstat()
    require(folder.is_absolute() and folder.resolve(strict=True) == folder
            and stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid()
            and stat.S_IMODE(info.st_mode) == 0o700 and ROOT not in (folder, *folder.parents),
            'use a private directory outside the checkout')
    chain = []
    for path in (folder, *folder.parents):
        entry = path.lstat()
        # Sticky system scratch directories protect user-owned children.
        require(stat.S_ISDIR(entry.st_mode) and entry.st_uid in (0, os.getuid())
                and (not entry.st_mode & 0o022 or entry.st_mode & stat.S_ISVTX),
                'untrusted directory ancestry')
        # macOS mode bits alone do not rule out inherited ACL grants.
        listing = subprocess.run(['/bin/ls', '-ldne', '.'], cwd=path, env=ENV,
                                 stdin=subprocess.DEVNULL, capture_output=True)
        lines = listing.stdout.splitlines()
        require(listing.returncode == 0 and not listing.stderr and lines
                and (len(lines) > 1 or b'+' not in lines[0].split()[0])
                and all(re.match(rb'^\s*\d+: \S+ (?:inherited )?deny ', line) for line in lines[1:]),
                'unverified directory ACL')
        chain.append((entry.st_dev, entry.st_ino))
    require(expected is None or chain == expected, 'release directory changed')
    return chain


def sign_copy(root, unsigned, source, version, payload, revision, leaf, team, stage, stage_id):
    # Never sign through a caller-supplied handoff path. Keep the isolated
    # signing copy on failure until the operator reconciles the attempt.
    import shutil
    work = Path(tempfile.mkdtemp(dir='/private/tmp', prefix='DirectSign-'))
    work_id = private_directory(work)
    app = work / 'Thoroughly.app'
    run(work, '/usr/bin/ditto', '--norsrc', str(unsigned), str(app))
    require(verify(app, source) == (version, payload), 'unsigned copy changed')
    clean_revision(revision)
    check_identity(root, leaf, team)
    private_directory(stage, stage_id)
    private_directory(work, work_id)
    run(work, '/usr/bin/codesign', '--sign', leaf, '--timestamp', '--options', 'runtime', str(app))
    files = inventory(app, True, signed=True)
    require(all(files[k] == v for k, v in payload.items() if k != BINARY), 'signed resources changed')
    handoff = stage / 'Thoroughly.app'
    private_directory(stage, stage_id)
    require(not any(stage.iterdir()), 'unexpected staging contents')
    run(work, '/usr/bin/ditto', '--norsrc', str(app), str(handoff))
    private_directory(stage, stage_id)
    require(inventory(handoff, True, signed=True) == files, 'signed copy changed')
    private_directory(work, work_id)
    require(list(work.iterdir()) == [app] and inventory(app, True, signed=True) == files,
            'unexpected signing workspace contents')
    shutil.rmtree(work)
    return handoff, binding(revision, files)


def publish_stage(parent, parent_id, stage, stage_id, destination):
    # Publish the complete directory relative to the same open parent.
    import ctypes
    rename = ctypes.CDLL(None).renameatx_np
    rename.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    fd = os.open(parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        private_directory(parent, parent_id)
        private_directory(stage, stage_id)
        current = os.fstat(fd)
        require((current.st_dev, current.st_ino) == parent_id[0], 'output parent changed')
        # RENAME_EXCL refuses to replace even an empty destination.
        require(rename(fd, os.fsencode(stage.name), fd, os.fsencode(destination.name), 0x00000004) == 0,
                'cannot stage output')
        private_directory(destination, stage_id)
    finally:
        os.close(fd)


def distribute(root, args):
    final = args[0] == '--package-stapled'
    require((final and len(args) == 6) or (args[0] == '--sign-submission' and len(args) == 5),
            'invalid distribution stage or arguments')
    _, revision, leaf, team, folder = args[:5]
    requirement = signer(leaf, team)
    clean_revision(revision)
    parent = Path(folder)
    parent_id = private_directory(parent)
    destination = parent / ('Distribution' if final else 'Submission')
    require(not os.path.lexists(destination), 'destination exists')
    if final:
        expected = args[5]
        require(re.fullmatch(r'[0-9a-f]{64}', expected), 'signed payload digest required')
        submission_id = private_directory(parent / 'Submission')
        app = parent / 'Submission/Thoroughly.app'
        source = root / 'Source'
        source.mkdir()
        require(snapshot(source) == revision, 'revision moved')
    else:
        require(not any(parent.iterdir()), 'signing requires an empty private directory')
        check_identity(root, leaf, team)
        _, unsigned, source, version, payload = prepare(root, revision)
    private_directory(parent, parent_id)
    # Keep partial work in private custody on failure, including any signed app.
    stage = Path(tempfile.mkdtemp(dir=parent, prefix='.pending-'))
    stage_id = private_directory(stage)
    if final:
        private_directory(app.parent, submission_id)
    else:
        app, expected = sign_copy(root, unsigned, source, version, payload, revision, leaf, team,
                                  stage, stage_id)
    report = package(stage, app, source, requirement, revision, expected, final)
    clean_revision(revision)
    if final:
        private_directory(app.parent, submission_id)
    publish_stage(parent, parent_id, stage, stage_id, destination)
    return report


def dispatch(root, args):
    if len(args) == 3 and args[0] == '--check-identity':
        check_identity(root, args[1], args[2])
        return dict(identity_verified=True, distribution_ready=False)
    return distribute(root, args) if args else rehearse(root)


def main():
    require(sys.flags.isolated and os.getuid() == os.geteuid() != 0,
            'run with python3 -I as an ordinary user')
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='DirectCheck-', dir='/private/tmp') as folder:
        report = dispatch(Path(folder), sys.argv[1:])
    print(json.dumps(report, sort_keys=True))


if __name__ == '__main__':
    try:
        main()
    except Blocked as error:
        sys.exit('Blocked: ' + str(error))
    except Exception:
        sys.exit('Blocked: unexpected input, tool or storage failure')
