"""Guard the metadata decisions that feed unattended boot-generation updates."""

import importlib.util
import copy
import sys
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("updater", sys.argv.pop(1))
updater = importlib.util.module_from_spec(spec)
spec.loader.exec_module(updater)


class StableReleaseTests(unittest.TestCase):
    @staticmethod
    def desktop_record(name="claude-desktop", version="4.23118.0", **changes):
        fields = {"Package": name, "Version": version, "Architecture": "amd64",
                  "Filename": f"pool/main/{name[0]}/{name}/{name}_{version}_amd64.deb",
                  "SHA256": "a" * 64}
        fields.update(changes)
        return "\n".join(f"{key}: {value}" for key, value in fields.items())

    def test_desktop_index_selects_latest_numeric_version_independent_of_order(self):
        for name in updater.DESKTOP_APT_REPOSITORIES:
            entries = [self.desktop_record(name, version) for version in ("4.9.0", "4.23118.0", "4.100.0")]
            for records in (entries, list(reversed(entries))):
                pin = updater.desktop_app_pin(name, "\n\n".join(records))
                self.assertEqual(pin, {
                    "version": "4.23118.0",
                    "url": f"{updater.DESKTOP_APT_REPOSITORIES[name]}/pool/main/{name[0]}/{name}/{name}_4.23118.0_amd64.deb",
                    "hash": "sha256:" + "a" * 64,
                })

    def test_desktop_index_rejects_invalid_release_paths_and_digests(self):
        for change in ({"Version": "4.23118.0-beta"}, {"Version": "4.23119.0"},
                       {"Filename": "https://example.invalid/app.deb"},
                       {"Filename": "../app.deb"}, {"SHA256": "bad"}, {"SHA256": ""}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                updater.desktop_app_pin("claude-desktop", self.desktop_record(**change))

    def test_desktop_index_requires_requested_package_and_architecture(self):
        for change in ({"Package": "claude-code"}, {"Architecture": "arm64"}):
            with self.assertRaises(ValueError):
                updater.desktop_app_pin("claude-desktop", self.desktop_record(**change))
        index = self.desktop_record(Architecture="arm64") + "\n\n" + self.desktop_record()
        self.assertEqual(updater.desktop_app_pin("claude-desktop", index)["version"], "4.23118.0")
        with self.assertRaises(ValueError):
            updater.desktop_app_pin("claude-desktop", "")

    def test_desktop_index_rejects_ambiguous_records_and_downgrades(self):
        first = self.desktop_record()
        with self.assertRaises(ValueError):
            updater.desktop_app_pin("claude-desktop", first + "\n\n" + self.desktop_record(SHA256="b" * 64))
        with self.assertRaises(ValueError):
            updater.desktop_app_pin("claude-desktop", first + "\nSHA256: " + "b" * 64)
        with self.assertRaisesRegex(ValueError, "downgrade"):
            updater.desktop_app_pin("claude-desktop", first, previous_version="4.23119.0")

    def test_desktop_indexes_decode_gzip_and_debian_continuations(self):
        for name in updater.DESKTOP_APT_REPOSITORIES:
            record = self.desktop_record(name) + "\nDescription: Desktop\n Package: misleading continuation\n"
            data = record.replace("\n", "\r\n").encode()
            if name == "chatgpt":
                data = updater.gzip.compress(data)
            with patch.object(updater, "fetch", return_value=data) as fetch:
                pin = updater.fetch_desktop_app_pin(name)
                self.assertEqual(pin["version"], "4.23118.0")
                fetch.assert_called_once_with(updater.desktop_app_index(name))

    def test_rate_limited_github_metadata_uses_existing_gh_authentication(self):
        url = 'https://api.github.com/repos/example/project/releases/latest'
        for code in (403, 429):
            error = updater.urllib.error.HTTPError(url, code, 'rate limited', {}, None)
            result = updater.subprocess.CompletedProcess(['gh'], 0, stdout=b'{"tag_name":"v1.0.0"}')
            with self.subTest(code=code), \
                    patch.object(updater.urllib.request, 'urlopen', side_effect=error), \
                    patch.object(updater.shutil, 'which', return_value='/bin/gh'), \
                    patch.object(updater.subprocess, 'run', return_value=result) as run:
                self.assertEqual(updater.fetch(url), result.stdout)
                run.assert_called_once_with(['gh', 'api', '--hostname', 'github.com', url],
                                            capture_output=True, timeout=60)

    def test_github_authentication_is_not_used_for_other_hosts_or_errors(self):
        for url, code in [('https://example.invalid/releases', 403),
                          ('https://api.github.com.example.invalid/releases', 403),
                          ('https://api.github.com/repos/example/project', 404)]:
            error = updater.urllib.error.HTTPError(url, code, 'unavailable', {}, None)
            with self.subTest(url=url, code=code), \
                    patch.object(updater.urllib.request, 'urlopen', side_effect=error), \
                    patch.object(updater.subprocess, 'run') as run:
                with self.assertRaises(ValueError):
                    updater.fetch(url)
                run.assert_not_called()

    def test_failed_authenticated_fetch_does_not_expose_diagnostics(self):
        url = 'https://api.github.com/repos/example/project/releases/latest'
        error = updater.urllib.error.HTTPError(url, 403, 'rate limited', {}, None)
        result = updater.subprocess.CompletedProcess(['gh'], 1, stdout=b'', stderr=b'private diagnostic')
        with patch.object(updater.urllib.request, 'urlopen', side_effect=error), \
                patch.object(updater.shutil, 'which', return_value='/bin/gh'), \
                patch.object(updater.subprocess, 'run', return_value=result):
            with self.assertRaisesRegex(ValueError, '^Authenticated GitHub metadata unavailable:') as raised:
                updater.fetch(url)
            self.assertNotIn('private diagnostic', str(raised.exception))

    def test_zcode_requires_official_matching_stable_download(self):
        url = updater.ZCODE_RELEASES_URL
        page = f"""
        {url}/3.15.1/linux-x64/ZCode-3.15.1-linux-x64.AppImage
        {url}/3.16.3/linux-x64/ZCode-3.16.3-linux-x64.AppImage
        {url}/3.17.0-rc1/linux-x64/ZCode-3.17.0-rc1-linux-x64.AppImage
        """
        self.assertEqual(updater.zcode_version(page), "3.16.3")
        for invalid in (page.replace(url, "https://example.invalid"),
                        f"{url}/3.16.3/linux-x64/ZCode-3.17.0-linux-x64.AppImage"):
            with self.assertRaises(ValueError):
                updater.zcode_version(invalid)

    def test_zcode_requires_matching_runtime_and_checksum(self):
        archive = {"target": "linux-x64", "version": "3.16.3",
                   "fileName": "zcode-server-linux-x64.tar.gz",
                   "urls": ["zcode-server-linux-x64.tar.gz"], "sha256": "a" * 64}
        manifest = {"schemaVersion": 1, "version": "3.16.3", "archives": [archive]}
        self.assertEqual(updater.zcode_pin(manifest, "3.16.3")["hash"], "sha256:" + "a" * 64)
        for changes in ({"schemaVersion": 2}, {"version": "3.17.0"},
                        {"archives": []}, {"archives": [archive, archive]}):
            with self.assertRaises(ValueError):
                updater.zcode_pin(dict(manifest, **changes), "3.16.3")
        for changes in ({"target": "darwin-arm64"}, {"sha256": "bad"},
                        {"version": "3.17.0"}, {"fileName": "wrong.tar.gz"},
                        {"urls": ["https://example.invalid/runtime.tar.gz"]}):
            invalid = copy.deepcopy(manifest)
            invalid["archives"][0].update(changes)
            with self.assertRaises(ValueError):
                updater.zcode_pin(invalid, "3.16.3")

    def test_antigravity_requires_matching_stable_linux_asset_and_checksum(self):
        manifest = {
            "version": "1.4.7",
            "url": "https://storage.googleapis.com/antigravity-public/antigravity-cli/1.4.7-5900205422411776/linux-x64/cli_linux_x64.tar.gz",
            "sha512": "a" * 128,
        }
        self.assertEqual(updater.antigravity_pin(manifest)["hash"], "sha512:" + "a" * 128)
        for changes in ({"version": "1.4.7-rc1"}, {"version": "1.4.8"},
                        {"sha512": "bad"}, {"url": manifest["url"].replace("linux-x64", "darwin-arm")}):
            with self.assertRaises(ValueError):
                updater.antigravity_pin(dict(manifest, **changes))

    def test_compiler_tracks_exact_stable_driver_bundle(self):
        release = {'tag_name': 'v1.38.0', 'draft': False, 'prerelease': False,
                   'assets': [{'name': 'linux-npu-driver-v1.38.0.build-ubuntu2404.tar.gz',
                               'digest': 'sha256:' + 'a' * 64, 'browser_download_url': 'https://example.invalid/bundle'}]}
        self.assertEqual(updater.npu_compiler_pin(release)['version'], '1.38.0')
        for change in ({'prerelease': True}, {'assets': []}, {'tag_name': 'v1.39.0'}):
            with self.assertRaises(ValueError):
                updater.npu_compiler_pin(dict(release, **change))

    def test_openvino_requires_stable_matching_non_yanked_wheel(self):
        wheel = {'filename': 'openvino-2026.4.1-build-cp313-cp313-manylinux_2_28_x86_64.whl',
                 'digests': {'sha256': 'a' * 64}, 'url': 'https://example.invalid/wheel'}
        metadata = {'info': {'version': '2026.4.1'}, 'urls': [wheel]}
        self.assertEqual(updater.openvino_wheel_pin(metadata, '2026.4.1')['hash'], 'sha256:' + 'a' * 64)
        for version in ('2026.4.0', '2026.4.1rc1'):
            with self.assertRaises(ValueError):
                updater.openvino_wheel_pin(metadata, version)
        for changes in ({'yanked': True}, {'digests': {'sha256': 'bad'}}, {'filename': 'wrong-platform.whl'}):
            with self.assertRaises(ValueError):
                updater.openvino_wheel_pin(dict(metadata, urls=[dict(wheel, **changes)]), '2026.4.1')

    def test_nvidia_requires_recommended_production_release(self):
        info = {"IsBeta": "0", "IsFeaturePreview": "0", "IsRecommended": "1", "DisplayVersion": "595.104.02"}

        def response(data):
            return {"Success": "1", "IDS": [{"downloadInfo": data}]}

        self.assertEqual(updater.production_driver(response(info)), "595.104.02")
        for field, value in [("IsBeta", "1"), ("IsFeaturePreview", "1"), ("IsRecommended", "0")]:
            with self.assertRaises(ValueError):
                updater.production_driver(response(dict(info, **{field: value})))

    def test_numeric_version_is_not_proof_of_current_stable(self):
        channels = {"editor": {"version": "2.1.0", "source": "https://example.invalid/stable"}}
        updater.compare_channels({"editor": "2.1.0"}, channels)
        for actual in ({"editor": "2.0.0"}, {"editor": "2.2.0"}, {}, {"editor": "2.1.0-rc1"}):
            with self.assertRaises(ValueError):
                updater.compare_channels(actual, channels)

    def test_github_rejects_prereleases_and_missing_digests(self):
        release = {
            "tag_name": "v1.2.3", "draft": False, "prerelease": False,
            "assets": [{"name": "binary", "digest": "sha256:" + "a" * 64}],
        }
        self.assertEqual(updater.github_pin(release, "binary")["version"], "1.2.3")
        codex = dict(release, tag_name="rust-v0.177.1")
        self.assertEqual(updater.github_pin(codex, "binary", "rust-v")["version"], "0.177.1")
        with self.assertRaises(ValueError):
            updater.github_pin(dict(codex, tag_name="rust-v0.178.0-rc1"), "binary", "rust-v")
        for field in ("draft", "prerelease"):
            with self.assertRaises(ValueError):
                updater.github_pin(dict(release, **{field: True}), "binary")
        for tag in ("v2.0.0-rc1", "nightly", "v2.0.0beta1"):
            with self.assertRaises(ValueError):
                updater.github_pin(dict(release, tag_name=tag), "binary")
        for digest in (None, "", "sha256:abc", "md5:" + "a" * 32):
            with self.assertRaises(ValueError):
                updater.github_pin(dict(release, assets=[{"name": "binary", "digest": digest}]), "binary")

    def test_python_uses_highest_stable_minor_not_latest_release_date(self):
        def release(name, prerelease=False, published=True):
            return {"name": name, "pre_release": prerelease, "is_published": published}
        versions = [
            release("Python 3.13.12"), release("Python 3.14.8"),
            release("Python 3.15.0rc3", True), release("Python 3.15.0", published=False),
            release("Python install manager 26.3"),
        ]
        self.assertEqual(updater.newest_python(versions), "3.14.8")
        versions.append(release("Python 3.15.0"))
        self.assertEqual(updater.newest_python(versions), "3.15.0")

    def test_nixos_requires_an_official_released_installer_link(self):
        page = """
        https://channels.nixos.org/nixos-25.11/latest-nixos-minimal-x86_64-linux.iso
        https://channels.nixos.org/nixos-26.05/latest-nixos-minimal-x86_64-linux.iso
        https://channels.nixos.org/nixos-unstable/latest-nixos-minimal-x86_64-linux.iso
        https://github.com/nixos/nixpkgs/tree/nixos-26.11
        """
        self.assertEqual(updater.stable_series(page), "26.05")
        with self.assertRaises(ValueError):
            updater.stable_series("unexpected upstream page")

    def test_advances_both_branches_without_changing_state_version(self):
        flake = '''nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
        url = "github:nix-community/home-manager/release-26.05";
        system.stateVersion = "25.11";'''
        updated = updater.update_branches(flake, "26.11")
        self.assertIn("nixos-26.11", updated)
        self.assertIn("release-26.11", updated)
        self.assertIn('stateVersion = "25.11"', updated)
        with self.assertRaises(ValueError):
            updater.update_branches(flake, "25.11")
        with self.assertRaises(ValueError):
            updater.update_branches(flake + flake, "26.11")

    def test_version_order_does_not_downgrade_or_accept_prereleases(self):
        updater.no_downgrade("example", "1.9.9", "1.10.0")
        with self.assertRaises(ValueError):
            updater.no_downgrade("example", "1.10.0", "1.9.9")
        with self.assertRaises(ValueError):
            updater.no_downgrade("example", "1.10.0", "2.0.0-rc.1")


if __name__ == "__main__":
    unittest.main()
