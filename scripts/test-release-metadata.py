#!/usr/bin/env python3
"""Offline regression checks for release deployment, license notices and documentation."""
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), Path(__file__).with_name(name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


deployment = load("verify-macos-deployment")
notices = load("collect-binary-notices")


class ReleaseMetadataTests(unittest.TestCase):
    def test_accepts_supported_native_minimum(self):
        self.assertEqual(deployment.verify_output(" cmd LC_BUILD_VERSION\n minos 14.0\n sdk 27.2\n", "14.0"), ["14.0"])

    def test_rejects_host_sdk_minimum_leaking_into_helper(self):
        with self.assertRaises(ValueError):
            deployment.verify_output(" minos 27.2\n sdk 27.2\n", "14.0")

    def test_checks_every_architecture(self):
        with self.assertRaises(ValueError):
            deployment.verify_output("arm64:\n minos 14.0\nx86_64:\n minos 15.0\n", "14.0")

    def test_accepts_legacy_version_command(self):
        self.assertEqual(deployment.verify_output(" cmd LC_VERSION_MIN_MACOSX\n cmdsize 16\n version 13.0\n sdk 14.0\n", "14.0"), ["13.0"])

    def test_rejects_missing_native_metadata(self):
        with self.assertRaises(ValueError):
            deployment.verify_output("not a Mach-O file", "14.0")

    def test_links_only_binary_dependencies(self):
        output = "ascd: go1.27.3\n mod example.com/main (devel)\n dep example.com/A v1.2.3 hash\n dep example.com/B/v2 v2.0.1 hash\n build GOARCH=arm64"
        self.assertEqual(notices.linked_modules(output), [("example.com/A", "v1.2.3"), ("example.com/B/v2", "v2.0.1")])
        self.assertEqual(notices.module_escape("example.com/A"), "example.com/!a")

    def test_rejects_local_module_replacement(self):
        with self.assertRaises(ValueError):
            notices.linked_modules("dep example.com/a v1.0.0 hash\n=> ../private-source (devel)")

    def test_rejects_unsafe_module_path(self):
        with self.assertRaises(ValueError):
            notices.linked_modules("dep example.com/../a v1.0.0 hash")

    def test_requires_actual_license_not_just_attribution(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / "NOTICE").write_text("Attribution")
            with self.assertRaises(ValueError):
                notices.source_notices(directory)
            (directory / "LICENSE").write_text("License text")
            (directory / "credentials.json").write_text("Not a license")
            self.assertEqual(notices.source_notices(directory), [("LICENSE", "License text"), ("NOTICE", "Attribution")])


class PublicReleaseDocumentationTests(unittest.TestCase):
    start = "<!-- current-release:start -->"
    end = "<!-- current-release:end -->"

    @classmethod
    def setUpClass(cls):
        cls.generator = load("sync-public-release-doc")
        cls.document = (Path(__file__).resolve().parents[1] / "docs" / "public-release.md").read_text()

    def release(self, tag):
        dmg = f"BlitzNeo-{tag.removeprefix('v')}-arm64.dmg"
        return {"tag_name": tag, "draft": False, "prerelease": False, "assets": [
            {"name": dmg, "state": "uploaded", "size": 2048},
            {"name": "SHA256SUMS", "state": "uploaded", "size": 96},
        ]}

    def update(self, document, release, version="1.1.0", build=118, asc_script='ASC_VERSION="8.0.0"\n'):
        return self.generator.update_document(document, release, {"version": version, "buildNumber": build}, asc_script)

    def parts(self, document):
        self.assertEqual(document.count(self.start), 1)
        self.assertEqual(document.count(self.end), 1)
        before, rest = document.split(self.start)
        generated, after = rest.split(self.end)
        return before, generated, after

    def test_publication_refreshes_only_the_marked_release_and_is_idempotent(self):
        manual_note = "\nManual note about 1.0.95 and BlitzNeo-1.0.95-arm64.dmg.\n"
        source = self.document + manual_note
        old = self.update(source, self.release("1.0.95"), "1.0.95", 117, 'ASC_VERSION="7.9.0"\n')
        before, old_section, after = self.parts(old)
        self.assertIn("build/public/1.0.95-build117/BlitzNeo-1.0.95-arm64.dmg", old_section)
        original_before, _, original_after = self.parts(source)
        self.assertEqual((before, after), (original_before, original_after))
        for tag in ("1.1.0", "v1.1.0"):
            with self.subTest(tag=tag):
                release = self.release(tag)
                updated = self.update(old, release)
                new_before, section, new_after = self.parts(updated)
                self.assertEqual((new_before, new_after), (before, after))
                path = "build/public/1.1.0-build118/BlitzNeo-1.1.0-arm64.dmg"
                self.assertIn(path, section)
                visible_metadata = section.replace(path, "")
                for value in ("1.1.0", "118", "8.0.0"):
                    self.assertIn(value, visible_metadata)
                self.assertNotIn("1.0.95", section)
                self.assertEqual(self.update(updated, release), updated)

    def test_requires_matching_published_stable_tag_and_uploaded_dmg(self):
        for changes in ({"draft": True}, {"prerelease": True}, {"tag_name": "1.1.1"},
                        {"tag_name": "v1.1.0-beta.1"}, {"assets": []}, {"assets": None}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.update(self.document, {**self.release("1.1.0"), **changes})
        for changes in ({"name": "BlitzNeo-1.0.95-arm64.dmg"}, {"state": "starter"},
                        {"size": 0}, {"size": None}, {"size": True}, {"size": "2048"}):
            with self.subTest(asset=changes), self.assertRaises(ValueError):
                release = self.release("1.1.0")
                release["assets"][0].update(changes)
                self.update(self.document, release)

    def test_rejects_missing_build_or_asc_pin(self):
        for options in ({"build": None}, {"build": 0}, {"asc_script": "# ASC pin missing\n"}):
            with self.subTest(options=options), self.assertRaises(ValueError):
                self.update(self.document, self.release("1.1.0"), **options)

    def test_rejects_missing_repeated_or_misordered_markers(self):
        for document in (self.document.replace(self.end, ""), self.document.replace(self.start, ""),
                         self.document + self.start + self.end, self.end + "\n" + self.start):
            with self.subTest(document=document[-70:]), self.assertRaises(ValueError):
                self.update(document, self.release("1.1.0"))

    def test_cli_uses_tagged_metadata_and_checks_without_writing(self):
        release = self.release("v1.1.0")
        expected = self.update(self.document, release)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "scripts").mkdir()
            (root / "docs").mkdir()
            script = root / "scripts" / "sync-public-release-doc.py"
            shutil.copyfile(self.generator.__file__, script)
            document = root / "docs" / "public-release.md"
            before, _, after = self.parts(self.document)
            stale = f"{before}{self.start}\nOutdated release.\n{self.end}{after}"
            document.write_text(stale)
            package = root / "package.json"
            asc = root / "scripts" / "build-asc-helper.sh"
            event = root / "release.json"
            package.write_text(json.dumps({"version": "1.1.0", "buildNumber": 118}))
            asc.write_text('ASC_VERSION="8.0.0"\n')
            env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")

            def git(*args):
                subprocess.run(["git", "-c", "user.name=Release Test", "-c", "user.email=test@example.test", *args],
                               cwd=root, env=env, capture_output=True, check=True)

            def run_cli(*flags):
                return subprocess.run([sys.executable, "-B", str(script), *flags, str(event)],
                                      cwd=root, env=env, capture_output=True, text=True)

            git("init", "-b", "main")
            git("add", "package.json", "scripts", "docs")
            git("commit", "-m", "Released version")
            git("tag", "-a", "v1.1.0", "-m", "1.1.0")
            package.write_text(json.dumps({"version": "2.0.0", "buildNumber": 201}))
            asc.write_text('ASC_VERSION="9.0.0"\n')
            git("commit", "-am", "Prepare upcoming version")

            event.write_text(json.dumps(release))
            self.assertNotEqual(run_cli("--check").returncode, 0)
            self.assertEqual(document.read_bytes(), stale.encode())
            result = run_cli()
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(document.read_bytes(), expected.encode())
            self.assertEqual(run_cli("--check").returncode, 0)

            event.write_text(json.dumps({**release, "assets": []}))
            self.assertNotEqual(run_cli().returncode, 0)
            self.assertEqual(document.read_bytes(), expected.encode())


if __name__ == "__main__":
    unittest.main()
