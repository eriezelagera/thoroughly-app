"""Local guard regressions. Never invoke Xcode or a signing identity here."""

import copy
import os
from pathlib import Path
import plistlib
import runpy
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
release = SimpleNamespace(**runpy.run_path(str(ROOT / 'Scripts/direct_release.py')))


class DirectChecks(unittest.TestCase):
    def test_only_the_binary_can_contain_the_exact_temp_prefix_literal(self):
        literal = b'\0/private/var/folders/\0'
        release.check_metadata({release.BINARY: literal}, ROOT)
        for name, data in [('resource', literal), (release.BINARY, b'\0/private/var/folders/id/\0'),
                           (release.BINARY, b'/var/folders/id/'), (release.BINARY, literal + b'/Users/example'),
                           (release.BINARY, literal + b'/private/tmp/example')]:
            with self.subTest(name=name), self.assertRaisesRegex(release.Blocked, 'private metadata'):
                release.check_metadata({name: data}, ROOT)

    def test_missing_committed_inputs_stop_before_build(self):
        def git(*args):
            if args[0] == 'ls-tree':
                return b''
            return os.fsencode(ROOT) if args[-1] == '--show-toplevel' else b'head'

        with tempfile.TemporaryDirectory() as tmp, patch.dict(
                release.snapshot.__globals__, git=git, build=unittest.mock.Mock()) as env:
            with self.assertRaisesRegex(release.Blocked, 'missing committed'):
                release.rehearse(Path(tmp))
            env['build'].assert_not_called()

    def test_committed_input_must_be_a_regular_file_below_root(self):
        with tempfile.TemporaryDirectory() as tmp:
            parent = Path(tmp).resolve()
            root = parent / 'source'
            root.mkdir()
            (root / 'sub').mkdir()
            outside = parent / 'sample'
            outside.write_bytes(b'input')
            leaf = root / 'sub/sample'
            leaf.write_bytes(b'input')
            release.check_input(root, 'sub/sample', b'input')
            with self.assertRaises(release.Blocked):
                release.check_input(root, 'sub/sample', b'edit')
            (root / 'alias').symlink_to(parent)
            for name in ('alias/sample', '../sample', 'sub', str(outside)):
                with self.subTest(name=name), self.assertRaises(release.Blocked):
                    release.check_input(root, name, b'input')
            leaf.unlink()
            for create in (lambda p: p.symlink_to(outside), lambda p: os.link(outside, p), os.mkfifo):
                create(leaf)
                with self.assertRaises(release.Blocked):
                    release.check_input(root, 'sub/sample', b'input')
                leaf.unlink()

    def test_effective_signing_and_channel_settings(self):
        valid = dict(CONFIGURATION='Release', PRODUCT_BUNDLE_IDENTIFIER='com.prgrnnr.Thoroughly',
                     MACOSX_DEPLOYMENT_TARGET='14.0', ENABLE_HARDENED_RUNTIME='YES',
                     ENABLE_APP_SANDBOX='NO', ONLY_ACTIVE_ARCH='NO', CODE_SIGN_STYLE='Manual',
                     CODE_SIGNING_ALLOWED='NO', CODE_SIGNING_REQUIRED='NO',
                     CODE_SIGN_INJECT_BASE_ENTITLEMENTS='NO', ARCHS='x86_64 arm64',
                     ENABLE_CODE_COVERAGE='NO', CLANG_COVERAGE_MAPPING='NO',
                     OTHER_LDFLAGS='-Wl,-no_adhoc_codesign')
        release.settings(valid)
        for key in ('ENABLE_CODE_COVERAGE', 'CLANG_COVERAGE_MAPPING'):
            with self.subTest(missing=key), self.assertRaises(release.Blocked):
                release.settings({k: v for k, v in valid.items() if k != key})
            with self.subTest(enabled=key), self.assertRaises(release.Blocked):
                release.settings({**valid, key: 'YES'})
        with self.assertRaises(release.Blocked):
            release.settings(dict(valid, OTHER_LDFLAGS='-Wl,-no_adhoc_codesign -Wl,-adhoc_codesign'))
        for key, value in dict(CODE_SIGNING_ALLOWED='YES', CODE_SIGNING_REQUIRED='YES',
                               CODE_SIGN_IDENTITY='-', CODE_SIGN_INJECT_BASE_ENTITLEMENTS='YES',
                               CODE_SIGN_ENTITLEMENTS='unexpected', DEVELOPMENT_TEAM='unexpected',
                               CODE_SIGN_STYLE='Automatic', OTHER_CODE_SIGN_FLAGS='unexpected',
                               ENABLE_HARDENED_RUNTIME='NO', ENABLE_APP_SANDBOX='YES',
                               CONFIGURATION='Debug', MACOSX_DEPLOYMENT_TARGET='15.0',
                               PRODUCT_BUNDLE_IDENTIFIER='other', ARCHS='arm64',
                               OTHER_LDFLAGS='', SWIFT_ACTIVE_COMPILATION_CONDITIONS='APP_STORE').items():
            with self.subTest(key=key), self.assertRaises(release.Blocked):
                release.settings({**valid, key: value})

    def test_legacy_and_changed_declarations(self):
        expected = plistlib.loads((ROOT / release.PRIVACY).read_bytes())
        release.privacy(expected, expected)
        old = copy.deepcopy(expected)
        old['NSPrivacyAccessedAPITypes'].pop(0)
        for bad in (old, dict(expected, NSPrivacyTracking=True),
                    dict(expected, NSPrivacyCollectedDataTypes=['unexpected'])):
            for source in (expected, bad):
                with self.assertRaises(release.Blocked):
                    release.privacy(bad, source)

    def test_profile_sections_in_either_slice_block(self):
        clean = b'cmd LC_BUILD_VERSION\n  minos 14.0\n  sectname __text\n'
        for section in (b'__llvm_prf_cnts', b'__llvm_prf_data', b'__llvm_covmap', b'__llvm_covfun'):
            bad = clean + b'  sectname ' + section + b'\n'
            for slices in ([clean, bad], [bad, clean]):
                with self.subTest(section=section, first=slices[0] == bad), patch.dict(
                        release.executable.__globals__,
                        run=unittest.mock.Mock(side_effect=[b'x86_64 arm64', *slices])):
                    with self.assertRaisesRegex(release.Blocked, 'profiling'):
                        release.executable(ROOT)

    def test_signature_on_either_slice_blocks(self):
        unsigned = b'cmd LC_BUILD_VERSION\n  minos 14.0\n'
        for bad in (b'cmd LC_CODE_SIGNATURE\n' + unsigned, b'', b'LC_BUILD_VERSION minos 15.0'):
            for slices in ([unsigned, bad], [bad, unsigned]):
                with patch.dict(release.executable.__globals__,
                                run=unittest.mock.Mock(side_effect=[b'x86_64 arm64', *slices])):
                    with self.assertRaises(release.Blocked):
                        release.executable(ROOT)

    def test_bundle_inclusions_and_aliases(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp)
            names = ['Contents/Info.plist', 'Contents/PkgInfo', release.BINARY]
            names += [release.RESOURCES + path for path in (
                'AppIcon.icns', 'Assets.car', 'en.lproj/Localizable.strings', 'PrivacyInfo.xcprivacy',
                'en.lproj/Localizable.stringsdict',
                release.CORE + 'Info.plist', release.CORE + 'Resources/builtin/catalog.json',
                release.CORE + 'Resources/Prompts/v1.json')]
            names += [release.RESOURCES + 'Notices/' + name for name in release.NOTICES]
            for name in names:
                (app / name).parent.mkdir(exist_ok=True, parents=True)
                (app / name).write_bytes(b'x')
            (app / release.BINARY).chmod(0o700)
            self.assertEqual(set(release.inventory(app, True)), set(names))
            plurals = app / release.RESOURCES / 'en.lproj/Localizable.stringsdict'
            plurals.unlink()
            with self.assertRaisesRegex(release.Blocked, 'missing resource'):
                release.inventory(app, True)
            plurals.write_bytes(b'x')
            prompt = app / release.RESOURCES / release.CORE / 'Resources/Prompts/v1.json'
            prompt.unlink()
            with self.assertRaises(release.Blocked):
                release.inventory(app, True)
            prompt.write_bytes(b'x')
            for name in ('Contents/embedded.provisionprofile', 'Contents/_CodeSignature',
                         'Contents/Resources/report.log', '__MACOSX'):
                item = app / name
                item.write_bytes(b'x')
                with self.assertRaises(release.Blocked):
                    release.inventory(app, True)
                item.unlink()
            notice = app / names[-1]
            notice.unlink()
            with self.assertRaises(release.Blocked):
                release.inventory(app, True)
            for link in (os.symlink, os.link):
                link(app / names[-2], notice)
                with self.assertRaises(release.Blocked):
                    release.inventory(app, True)
                notice.unlink()


class DistributionChecks(unittest.TestCase):
    revision = 'a' * 64
    leaf = 'F' * 40
    team = 'A' * 10

    def test_check_identity_cannot_build_or_sign(self):
        with patch.dict(release.dispatch.__globals__, check_identity=unittest.mock.Mock(),
                        distribute=unittest.mock.Mock(), rehearse=unittest.mock.Mock()) as env:
            result = release.dispatch(ROOT, ['--check-identity', self.leaf, self.team])
            env['check_identity'].assert_called_once_with(ROOT, self.leaf, self.team)
            env['rehearse'].assert_not_called()
            env['distribute'].assert_not_called()
            self.assertFalse(result['distribution_ready'])
            self.assertNotIn(self.leaf, str(result))

    def test_matching_display_name_without_apple_policy_never_builds(self):
        identity = f'  1) {self.leaf} "Developer ID Application: Example ({self.team})"'
        with tempfile.TemporaryDirectory() as tmp, patch.dict(
                release.distribute.__globals__, clean_revision=lambda _: None,
                certified_leaf=unittest.mock.Mock(side_effect=release.Blocked('wrong policy')),
                run=unittest.mock.Mock(return_value=identity.encode()), prepare=unittest.mock.Mock()) as env:
            parent = Path(tmp).resolve()
            with self.assertRaisesRegex(release.Blocked, 'wrong policy'):
                release.distribute(ROOT, ['--sign-submission', self.revision, self.leaf,
                                          self.team, str(parent)])
            env['prepare'].assert_not_called()
            self.assertFalse(any('--sign' in c.args for c in env['run'].call_args_list))

    def test_archive_permissions(self):
        import zipfile
        with tempfile.TemporaryDirectory() as tmp:
            for i, (name, mode) in enumerate([(release.BINARY, 0o100644), (release.BINARY, 0o104755),
                                              ('data', 0o100755), ('data', 0o100666)]):
                archive = Path(tmp) / f'{i}.zip'
                with zipfile.ZipFile(archive, 'x') as z:
                    x = zipfile.ZipInfo('Thoroughly.app/' + name)
                    x.external_attr = mode << 16
                    z.writestr(x, b'x')
                with self.subTest(mode=mode), self.assertRaises(release.Blocked):
                    release.check_zip(archive, {name: b'x'})
            with self.assertRaises(release.Blocked):
                release.check_mode(0o40777, directory=True)

    def test_certificate_chain_root_team_and_both_markers_are_required(self):
        import hashlib
        import ssl
        def cert(value):
            return ssl.DER_cert_to_PEM_cert(value).encode()

        leaf = hashlib.sha1(b'leaf').hexdigest().upper()
        chain = cert(b'leaf') + cert(b'issuer') + cert(b'root')
        valid = [cert(b'leaf'), chain, cert(b'root'), b'    OU=AAAAAAAAAA\n',
                 b'    1.2.840.113635.100.6.1.13: critical', b'    1.2.840.113635.100.6.2.6:']
        for index, bad in [(0, cert(b'other')), (1, chain.replace(cert(b'leaf'), cert(b'other'))),
                           (2, cert(b'other')), (3, b'    OU=BBBBBBBBBB\n'),
                           (4, b'    1.2.840.113635.100.6.1.130:'), (5, b'')]:
            outputs = valid.copy()
            outputs[index] = bad
            with self.subTest(index=index), patch.dict(release.certified_leaf.__globals__,
                    run=unittest.mock.Mock(side_effect=outputs)), self.assertRaises(release.Blocked):
                release.certified_leaf(ROOT, leaf, self.team)
        with patch.dict(release.certified_leaf.__globals__, run=unittest.mock.Mock(side_effect=valid)) as env:
            release.certified_leaf(ROOT, leaf, self.team)
            call = env['run'].call_args_list[1]
            self.assertIn('offline', call.args)
            self.assertIn('codeSign', call.args)
            self.assertEqual(call.kwargs['data'], b'leaf')

    def test_staging_rejects_directory_replacement_and_acl_grants(self):
        with tempfile.TemporaryDirectory() as tmp:
            parent = Path(tmp).resolve()
            stage = parent / 'stage'
            stage.mkdir(mode=0o700)
            parent_id = release.private_directory(parent)
            stage_id = release.private_directory(stage)
            stage.rename(parent / 'original')
            stage.mkdir(mode=0o700)
            with self.assertRaisesRegex(release.Blocked, 'directory changed'):
                release.publish_stage(parent, parent_id, stage, stage_id, parent / 'Submission')
            self.assertFalse((parent / 'Submission').exists())
            listing = SimpleNamespace(returncode=0, stderr=b'',
                                      stdout=b'drwx------+ 2 501 20 64 Jan 1 .\n 0: group:everyone allow add_file')
            with patch('subprocess.run', return_value=listing), self.assertRaisesRegex(release.Blocked, 'ACL'):
                release.private_directory(stage)

    def test_signing_uses_isolated_copy_and_detects_handoff_changes(self):
        # Intercept every tool call. Only the two fixture copies use real ditto.
        for changed in (False, True):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp).resolve()
                unsigned, stage, work = (root / name for name in ('input', 'stage', 'work'))
                for directory in (unsigned, stage, work):
                    directory.mkdir(mode=0o700)
                (unsigned / 'sample').write_bytes(b'original')
                payload = {release.BINARY: b'original'}
                actions = []

                def read(app, *args, **kwargs):
                    return {release.BINARY: (app / 'sample').read_bytes()}

                def tool(cwd, name, *args):
                    if name == '/usr/bin/ditto':
                        release.run(cwd, name, *args)
                        if changed and cwd == work and Path(args[-1]).parent == stage:
                            (Path(args[-1]) / 'sample').write_bytes(b'changed')
                    else:
                        self.assertEqual(name, '/usr/bin/codesign')
                        self.assertEqual(Path(args[-1]), work / 'Thoroughly.app')
                        self.assertEqual(actions, ['revision', 'identity'])
                        actions.append('simulate')
                        (Path(args[-1]) / 'sample').write_bytes(b'signed fixture')

                with patch.dict(release.sign_copy.__globals__, run=tool, inventory=read,
                                verify=lambda app, _: ('0.1.0', read(app)),
                                clean_revision=lambda _: actions.append('revision'),
                                check_identity=lambda *a: actions.append('identity')), \
                        patch('tempfile.mkdtemp', return_value=str(work)):
                    args = (root, unsigned, root, '0.1.0', payload, self.revision, self.leaf,
                            self.team, stage, release.private_directory(stage))
                    if changed:
                        with self.assertRaisesRegex(release.Blocked, 'signed copy changed'):
                            release.sign_copy(*args)
                        self.assertTrue(work.exists())
                    else:
                        result, digest = release.sign_copy(*args)
                        self.assertEqual(result.parent, stage)
                        self.assertEqual(digest, release.binding(self.revision, read(result)))
                        self.assertFalse(work.exists())
                self.assertEqual(read(unsigned), payload)

    def test_only_explicit_complete_request_can_reach_signing(self):
        sign = ['--sign-submission', self.revision, self.leaf, self.team, '/unused']
        for args in [sign[:-1], ['--sign', *sign[1:]], ['--package-stapled', *sign[1:]],
                     [*sign, 'extra'], [*sign[:2], '-', *sign[3:]], [*sign[:3], 'wrong', sign[-1]]]:
            with patch.dict(release.distribute.__globals__, run=unittest.mock.Mock()) as env:
                with self.assertRaises(release.Blocked):
                    release.distribute(ROOT, args)
                env['run'].assert_not_called()
        with patch.dict(release.dispatch.__globals__, rehearse=unittest.mock.Mock(),
                        distribute=unittest.mock.Mock()) as env:
            release.dispatch(ROOT, [])
            env['rehearse'].assert_called_once()
            env['distribute'].assert_not_called()

    def test_revision_and_local_changes_block(self):
        for outputs in [[b'b' * 64], [self.revision.encode(), b' M Build.command']]:
            with patch.dict(release.clean_revision.__globals__, git=unittest.mock.Mock(side_effect=outputs)):
                with self.assertRaises(release.Blocked):
                    release.clean_revision(self.revision)

    def test_signature_requires_release_identity_and_empty_entitlements_on_both_slices(self):
        requirement = release.signer(self.leaf, self.team)
        for value in [self.team, self.leaf, release.IDENTIFIER, 'anchor apple generic', '100.6.1.13']:
            self.assertIn(value, requirement)
        valid = (b'CodeDirectory v=20500 size=42 flags=0x10000(runtime) hashes=42\n'
                 b'Authority=Developer ID Application: Example\nTimestamp=Jan 1\n')
        empty = SimpleNamespace(returncode=0, stdout=b'')
        for details, data in [(valid, empty), (valid.replace(b'runtime', b'adhoc'), empty),
                              (valid.replace(b'Timestamp', b'Signed Time'), empty),
                              (valid.replace(b'Developer ID Application', b'Apple Development'), empty),
                              (valid, SimpleNamespace(returncode=1, stdout=b'')),
                              (valid, SimpleNamespace(returncode=0, stdout=b'get-task-allow'))]:
            tool = unittest.mock.Mock(side_effect=[b'', valid, details, b''])
            with patch.dict(release.signature.__globals__, run=tool), \
                    patch('subprocess.run', side_effect=[empty, data]):
                if details == valid and data == empty:
                    release.signature(ROOT, requirement, True)
                    self.assertIn('--all-architectures', tool.call_args_list[0].args)
                    self.assertIn(requirement, tool.call_args_list[0].args)
                    self.assertIn('stapler', tool.call_args.args)
                else:
                    with self.assertRaises(release.Blocked):
                        release.signature(ROOT, requirement, True)

    def test_payload_binds_binary_seal_resources_and_revision_except_ticket(self):
        files = {release.BINARY: b'bin', release.SEAL: b'seal', 'resource': b'text'}
        digest = release.binding(self.revision, files)
        self.assertEqual(digest, release.binding(self.revision, {**files, release.TICKET: b'ticket'}))
        self.assertNotEqual(digest, release.binding('b' * 64, files))
        for key in files:
            self.assertNotEqual(digest, release.binding(self.revision, {**files, key: b'changed'}))

    def test_zip_rejects_missing_extra_duplicate_and_substituted_members(self):
        import warnings
        import zipfile
        good = ('Thoroughly.app/file', b'data')
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / 'input.zip'
            for members in [[], [good, good], [good, ('../alias', b'x')], [(good[0], b'evil')]]:
                with warnings.catch_warnings(), zipfile.ZipFile(archive, 'w') as z:
                    warnings.simplefilter('ignore', UserWarning)
                    for name, data in members:
                        entry = zipfile.ZipInfo(name)
                        entry.external_attr = 0o100644 << 16
                        z.writestr(entry, data)
                with self.assertRaises(release.Blocked):
                    release.check_zip(archive, {'file': b'data'})

    def test_private_staging_and_exclusive_handoff(self):
        with tempfile.TemporaryDirectory() as tmp:
            parent = Path(tmp).resolve()
            release.private_directory(parent)
            alias = parent / 'alias'
            alias.symlink_to(parent)
            with self.assertRaises(release.Blocked):
                release.private_directory(alias)
            dest = parent / 'Submission'
            dest.mkdir()
            with patch.dict(release.distribute.__globals__, clean_revision=lambda _: None):
                with self.assertRaisesRegex(release.Blocked, 'destination exists'):
                    release.distribute(parent, ['--sign-submission', self.revision, self.leaf,
                                                self.team, str(parent)])

    def test_missing_or_wrong_identity_stops_before_build(self):
        for identity in [b'', b'  1) ' + self.leaf.encode() + b' "Apple Development: Demo (AAAAAAAAAA)"',
                         b'  1) ' + self.leaf.encode() + b' "Developer ID Application: Demo (BBBBBBBBBB)"']:
            with tempfile.TemporaryDirectory() as tmp, patch.dict(
                    release.distribute.__globals__, clean_revision=lambda _: None,
                    run=unittest.mock.Mock(return_value=identity), prepare=unittest.mock.Mock()) as env:
                parent = Path(tmp).resolve()
                with self.assertRaisesRegex(release.Blocked, 'identity unavailable'):
                    release.distribute(parent, ['--sign-submission', self.revision, self.leaf,
                                                self.team, str(parent)])
                env['prepare'].assert_not_called()
                self.assertEqual(list(parent.iterdir()), [])

    def test_final_stage_handoff_and_nonreplacement(self):
        with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory() as work:
            folder = Path(tmp).resolve()
            (folder / 'Submission').mkdir(mode=0o700)
            payload = {release.BINARY: b'file', release.SEAL: b'seal', release.TICKET: b'ticket'}
            args = ['--package-stapled', self.revision, self.leaf, self.team, str(folder),
                    release.binding(self.revision, payload)]
            with patch.dict(release.distribute.__globals__, clean_revision=lambda _: None,
                            snapshot=lambda _: self.revision, verify=lambda *a: ('0.1.0', payload),
                            signature=unittest.mock.Mock()) as env:
                with self.assertRaisesRegex(release.Blocked, 'handoff mismatch'):
                    release.distribute(Path(work), [*args[:-1], '0' * 64])
                env['signature'].assert_not_called()
                self.assertFalse((folder / 'Distribution').exists())
                def pair(stage, *unused):
                    (stage / 'example.zip').write_bytes(b'example')
                    (stage / 'example.zip.sha256').write_bytes(b'checksum')
                with tempfile.TemporaryDirectory() as fresh, patch.dict(env, package=pair):
                    release.distribute(Path(fresh), args)
                    self.assertEqual(len(list((folder / 'Distribution').iterdir())), 2)
                    with self.assertRaisesRegex(release.Blocked, 'destination exists'):
                        release.distribute(Path(fresh), args)

    def test_native_zip_roundtrip_and_ticket_failure_prevents_checksum(self):
        import hashlib
        files = {release.BINARY: b'executable', release.SEAL: b'seal', release.TICKET: b'ticket'}
        files['Contents/Info.plist'] = plistlib.dumps({'CFBundleVersion': '1'})
        expected = release.binding(self.revision, files)

        def verify(app, source, signed, stapled):
            self.assertTrue(signed and stapled)
            return '0.1.0', {n: (app / n).read_bytes() for n in files}

        for reject in (True, False):
            with tempfile.TemporaryDirectory() as tmp:
                stage = Path(tmp).resolve()
                app = stage / 'Submission/Thoroughly.app'
                for name, data in files.items():
                    (app / name).parent.mkdir(parents=True, exist_ok=True)
                    (app / name).write_bytes(data)
                (app / release.BINARY).chmod(0o755)
                ticket = app / release.TICKET
                submission = app.parent / 'Submission.zip'
                ticket.unlink()
                release.run(stage, '/usr/bin/ditto', '-c', '-k', '--keepParent', '--norsrc',
                            str(app), str(submission))
                ticket.write_bytes(files[release.TICKET])
                with self.assertRaisesRegex(release.Blocked, 'ZIP payload'):
                    release.check_submission(app, {**files, release.BINARY: b'other'})
                signature = unittest.mock.Mock(side_effect=[None, release.Blocked('ticket') if reject else None])
                with patch.dict(release.package.__globals__, verify=verify, signature=signature):
                    args = (stage, app, stage, 'requirement', self.revision, expected, True)
                    if reject:
                        with self.assertRaisesRegex(release.Blocked, 'ticket'):
                            release.package(*args)
                        self.assertFalse(list(stage.glob('*.sha256')))
                    else:
                        result = release.package(*args)
                        self.assertEqual(result['build'], '1')
                        archive, = stage.glob('*.zip')
                        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
                        self.assertEqual(result['zip_sha256'], digest)
                        self.assertEqual(Path(str(archive) + '.sha256').read_text(),
                                         f'{digest}  {archive.name}\n')
                    self.assertEqual(signature.call_count, 2)


if __name__ == '__main__':
    unittest.main()
