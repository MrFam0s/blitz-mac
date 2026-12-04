#!/usr/bin/env python3
"""Exercise the local publication command against a bare Git repository and a fake GitHub CLI."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
REPO = "MrFam0s/blitz-mac"
TAG = "1.0.80"
DOCUMENT = "docs/public-release.md"
PUBLISH = "scripts/publish-public-release.sh"
DMG = f"BlitzNeo-{TAG}-arm64.dmg"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def fake_gh(args):
    """Only implement the GitHub operations used by this workflow, backed by one local file."""
    state_file = Path(os.environ["BLITZ_TEST_GITHUB"])
    state = json.loads(state_file.read_text())
    release = state["release"]
    if args == ["api", f"repos/{REPO}/releases/latest"]:
        print(json.dumps(state["latest"]))
    elif args == ["api", f"repos/{REPO}/releases/{release['id']}"]:
        print(json.dumps(release))
    elif args[:3] == ["release", "view", TAG] and "--repo" in args and args[args.index("--repo") + 1] == REPO:
        print(release["id"])
    elif args[:3] == ["release", "download", TAG] and args[args.index("--pattern") + 1] == "SHA256SUMS":
        Path(args[args.index("--output") + 1]).write_text(state["checksums"])
        if state.get("replace_after_download"):
            release["assets"][0]["digest"] = "sha256:" + digest(b"replaced fixture")
            state_file.write_text(json.dumps(state))
    elif args[:4] == ["api", "--method", "PATCH", f"repos/{REPO}/releases/{release['id']}"]:
        expected = {
            ("-F", "draft=false"), ("-F", "prerelease=false"), ("-f", "make_latest=true"),
            ("-f", "target_commitish=" + release["target_commitish"]),
        }
        fields = set(zip(args[4::2], args[5::2]))
        if fields != expected:
            raise ValueError(f"Unexpected publication fields {args}")
        # GitHub creates the remote tag on publication when the draft specified a commit.
        if release["draft"]:
            subprocess.run(["git", "--git-dir", state["remote"], "tag", TAG, release["target_commitish"]], check=True)
        release["draft"] = False
        state["latest"] = release
        state["edits"] += 1
        state_file.write_text(json.dumps(state))
        print(json.dumps(release))
    else:
        raise ValueError(f"Unexpected GitHub call: {args}")


class PublicReleaseWorkflowTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        directory = Path(temporary.name)
        self.repo = directory / "checkout"
        self.repo.mkdir()
        self.remote = directory / "fork.git"
        self.github = directory / "github.json"
        bin_dir = directory / "bin"
        bin_dir.mkdir()
        fake = bin_dir / "gh"
        shutil.copyfile(__file__, fake)
        fake.chmod(0o755)
        self.env = {
            "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
            "TMPDIR": str(directory),
            "GIT_CONFIG_GLOBAL": str(directory / "gitconfig"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_ALLOW_PROTOCOL": "file",
            "GIT_TERMINAL_PROMPT": "0",
            "BLITZ_TEST_GITHUB": str(self.github),
        }
        self.git("init", "--bare", "-b", "main", str(self.remote))
        self.git("init", "-b", "main")
        self.git("config", "--global", "user.name", "Release Test")
        self.git("config", "--global", "user.email", "release@example.test")
        official = f"https://github.com/{REPO}"
        for url in (official, official + ".git"):
            self.git("config", "--global", "--add", f"url.{self.remote.as_uri()}.insteadOf", url)
        self.git("remote", "add", "fork", official + ".git")
        (self.repo / "docs").mkdir()
        (self.repo / "scripts").mkdir()
        for name in (DOCUMENT, PUBLISH, "scripts/sync-public-release-doc.py"):
            shutil.copyfile(ROOT / name, self.repo / name)
        doc = self.repo / DOCUMENT
        before, _, remaining = doc.read_text().partition("<!-- current-release:start -->")
        _, _, after = remaining.partition("<!-- current-release:end -->")
        doc.write_text(before + "<!-- current-release:start -->\nPrevious public release.\n<!-- current-release:end -->" + after)
        (self.repo / "package.json").write_text('{"version":"1.0.80","buildNumber":99}\n')
        (self.repo / "scripts/build-asc-helper.sh").write_text('ASC_VERSION="8.0.0"\n')
        self.git("add", ".")
        self.git("commit", "-m", "First build of 1.0.80")
        self.git("tag", "-a", "v1.0.80", "-m", "Build 99")
        (self.repo / "package.json").write_text('{"version":"1.0.80","buildNumber":100}\n')
        self.git("commit", "-am", "Build 100")
        target = self.git("rev-parse", "HEAD")
        (self.repo / "package.json").write_text('{"version":"2.0.0","buildNumber":200}\n')
        self.git("commit", "-am", "Prepare the next version")
        self.git("push", "fork", "main", "refs/tags/v1.0.80")
        self.base = self.git("rev-parse", "HEAD")
        payload = b"fixture disk image"
        checksums = f"{digest(payload)}  {DMG}\n"
        assets = [
            {"name": name, "state": "uploaded", "size": len(data), "digest": "sha256:" + digest(data)}
            for name, data in [(DMG, payload), ("SHA256SUMS", checksums.encode())]
        ]
        release = {"id": 18, "tag_name": TAG, "target_commitish": target, "draft": True, "prerelease": False, "assets": assets}
        self.github.write_text(json.dumps({
            "release": release, "latest": {**release, "id": 17, "draft": False, "tag_name": "1.0.79"},
            "edits": 0, "checksums": checksums, "remote": str(self.remote),
        }))

        # A dirty checkout on another branch must survive publication exactly as it is.
        self.git("switch", "-c", "unfinished")
        self.dirty = b"Uncommitted edits to the release guide\n"
        (self.repo / DOCUMENT).write_bytes(self.dirty)
        (self.repo / "notes.txt").write_text("unfinished\n")
        self.original_status = self.git("status", "--porcelain")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, env=self.env, check=True,
                              capture_output=True, text=True).stdout.strip()

    def publish(self, argument):
        return subprocess.run(["bash", PUBLISH, argument], cwd=self.repo, env=self.env,
                              capture_output=True, text=True, timeout=30)

    def remote_head(self):
        return self.git("--git-dir", str(self.remote), "rev-parse", "main")

    def assert_checkout_preserved(self):
        self.assertEqual(self.git("branch", "--show-current"), "unfinished")
        self.assertEqual(self.git("rev-parse", "HEAD"), self.base)
        self.assertEqual(self.git("status", "--porcelain"), self.original_status)
        self.assertEqual((self.repo / DOCUMENT).read_bytes(), self.dirty)
        self.assertEqual((self.repo / "notes.txt").read_text(), "unfinished\n")

    def test_publishes_once_and_synchronizes_only_the_public_guide(self):
        result = self.publish(TAG)
        self.assertEqual(result.returncode, 0, result.stderr)
        published_head = self.remote_head()
        self.assertEqual(self.git("--git-dir", str(self.remote), "rev-parse", "main^"), self.base)
        self.assertEqual(self.git("--git-dir", str(self.remote), "diff", "--name-only", self.base, published_head), DOCUMENT)
        published_doc = self.git("--git-dir", str(self.remote), "show", "main:" + DOCUMENT)
        self.assertIn("1.0.80, build 100", published_doc)
        self.assertIn("ASC 8.0.0", published_doc)
        self.assertIn("build/public/1.0.80-build100/" + DMG, published_doc)
        self.assertEqual(json.loads(self.github.read_text())["edits"], 1)
        self.assert_checkout_preserved()

        for argument in (TAG, "--sync-only"):
            with self.subTest(argument=argument):
                result = self.publish(argument)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(self.github.read_text())["edits"], 1)
                self.assertEqual(self.remote_head(), published_head)
                self.assert_checkout_preserved()

    def test_same_marketing_version_requires_a_higher_build_than_the_exact_latest_tag(self):
        state = json.loads(self.github.read_text())
        old_commit = self.git("rev-parse", "refs/tags/v1.0.80^{commit}")
        candidate = state["release"]["target_commitish"]
        state["latest"].update(tag_name="v1.0.80", target_commitish=old_commit)
        state["release"]["target_commitish"] = old_commit
        self.github.write_text(json.dumps(state))
        self.assertNotEqual(self.publish(TAG).returncode, 0)
        self.assertEqual(json.loads(self.github.read_text())["edits"], 0)
        state["release"]["target_commitish"] = candidate
        self.github.write_text(json.dumps(state))
        result = self.publish(TAG)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.github.read_text())["edits"], 1)
        self.assertEqual(self.git("--git-dir", str(self.remote), "rev-parse", "refs/tags/v1.0.80^{commit}"), old_commit)
        self.assertEqual(self.git("--git-dir", str(self.remote), "rev-parse", "refs/tags/1.0.80^{commit}"), candidate)
        self.assert_checkout_preserved()

    def test_rejects_invalid_or_changed_draft_before_publication(self):
        original = self.github.read_text()
        for problem in ("prerelease", "incomplete upload", "wrong checksum", "asset replaced after download"):
            with self.subTest(problem=problem):
                state = json.loads(original)
                if problem == "prerelease":
                    state["release"]["prerelease"] = True
                elif problem == "incomplete upload":
                    state["release"]["assets"][0]["state"] = "starter"
                elif problem == "wrong checksum":
                    state["checksums"] = f"{'0' * 64}  {DMG}\n"
                    # The checksum file itself is genuine, its declared DMG hash is wrong.
                    state["release"]["assets"][1]["digest"] = "sha256:" + digest(state["checksums"].encode())
                else:
                    state["replace_after_download"] = True
                self.github.write_text(json.dumps(state))
                result = self.publish(TAG)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(json.loads(self.github.read_text())["edits"], 0)
                self.assertEqual(self.remote_head(), self.base)
                self.assert_checkout_preserved()

    def test_sync_only_recovers_after_a_release_was_already_published(self):
        state = json.loads(self.github.read_text())
        state["release"]["draft"] = False
        state["latest"] = state["release"]
        self.github.write_text(json.dumps(state))
        self.git("--git-dir", str(self.remote), "tag", TAG, state["latest"]["target_commitish"])
        result = self.publish("--sync-only")
        self.assertEqual(result.returncode, 0, result.stderr)
        document = self.git("--git-dir", str(self.remote), "show", "main:" + DOCUMENT)
        self.assertIn("build/public/1.0.80-build100/" + DMG, document)
        self.assertEqual(json.loads(self.github.read_text())["edits"], 0)
        self.assert_checkout_preserved()


if __name__ == "__main__":
    if Path(sys.argv[0]).name == "gh":
        fake_gh(sys.argv[1:])
    else:
        unittest.main()
