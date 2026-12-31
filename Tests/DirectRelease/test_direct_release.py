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


if __name__ == '__main__':
    unittest.main()
