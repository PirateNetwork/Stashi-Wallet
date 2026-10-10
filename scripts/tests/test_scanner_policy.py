import hashlib
import json
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).parents[2]
APP = ROOT / 'app'


class ScannerPolicyTest(unittest.TestCase):
    def test_lockfile_cannot_reintroduce_ml_kit_scanner(self):
        lock = (APP / 'pubspec.lock').read_text(encoding='utf-8')
        self.assertNotRegex(lock, r'(?m)^  mobile_scanner:')
        self.assertRegex(lock, r'(?ms)^  flutter_zxing:.*?version: "3\.1\.0"')
        self.assertRegex(lock, r'(?ms)^  komodo_ui:.*?source: path')

    def test_vendored_catalogue_is_pristine_except_documented_scanner_patch(self):
        package = APP / 'third_party' / 'komodo_ui'
        upstream = json.loads((package / 'UPSTREAM.json').read_text(encoding='utf-8'))
        self.assertRegex(upstream['commit'], r'^[0-9a-f]{40}$')
        self.assertIn('Copyright (c) 2025 GLEEC', (package / 'LICENSE').read_text())
        pristine = upstream['unchanged_source_sha256_lf']
        actual_paths = {path.relative_to(package).as_posix() for path in (package / 'lib').rglob('*.dart')}
        self.assertEqual(actual_paths, set(pristine) | {'lib/src/input/qr_code_scanner.dart'})
        for relative, expected in pristine.items():
            with self.subTest(path=relative):
                normalized = (package / relative).read_text(encoding='utf-8')
                self.assertEqual(hashlib.sha256(normalized.encode()).hexdigest(), expected)

    def test_camera_permissions_remain_optional_and_minimal(self):
        manifest = ET.parse(APP / 'android/app/src/main/AndroidManifest.xml').getroot()
        android = '{http://schemas.android.com/apk/res/android}'
        tools = '{http://schemas.android.com/tools}'
        features = {node.attrib[android + 'name']: node for node in manifest.findall('uses-feature')}
        self.assertEqual(features['android.hardware.camera.any'].attrib[android + 'required'], 'false')
        permissions = {node.attrib[android + 'name']: node for node in manifest.findall('uses-permission')}
        self.assertIn('android.permission.CAMERA', permissions)
        for name in ('RECORD_AUDIO', 'WRITE_EXTERNAL_STORAGE'):
            self.assertEqual(permissions['android.permission.' + name].attrib[tools + 'node'], 'remove')
        services = {node.attrib[android + 'name']: node for node in manifest.findall('application/service')}
        self.assertEqual(services['com.google.android.gms.metadata.ModuleDependencies'].attrib[tools + 'node'], 'remove')

    def test_packaging_verifies_actual_runtime_and_merged_manifest(self):
        gradle = (APP / 'android/app/build.gradle').read_text(encoding='utf-8')
        self.assertIn('verify${suffix}OpenSourceScanner', gradle)
        self.assertIn('${variant.name}RuntimeClasspath', gradle)
        self.assertIn('resolvedConfiguration.resolvedArtifacts', gradle)
        self.assertIn('com.google.mlkit', gradle)
        self.assertIn('dependsOn(scannerTask)', gradle)
        self.assertIn('inputs.file(manifest)', gradle)

    def test_camera_routes_use_the_same_reader(self):
        for source in ('send/send_screen.dart', 'address_book/address_book_screen.dart'):
            text = (APP / 'lib/features' / source).read_text(encoding='utf-8')
            self.assertIn('const QrScannerScreen()', text)
            self.assertNotIn('mobile_scanner', text)


if __name__ == '__main__':
    unittest.main()
