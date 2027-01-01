from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / '.github/workflows/build.yml').read_text(encoding='utf-8')


class ReleaseWorkflowTest(unittest.TestCase):
    def test_workflow_only_runs_for_version_tags(self):
        self.assertIn("on:\n  push:\n    tags: ['v*']", WORKFLOW)
        for removed in [
            'workflow_dispatch:',
            'schedule:',
            'pull_request:',
            'branches: [main]',
            'create_release',
            'merge_request_id',
            'merge_request_url',
        ]:
            self.assertNotIn(removed, WORKFLOW)

    def test_release_matrix_contains_every_platform(self):
        for target in [
            'android-phone',
            'android-phone-playstore',
            'android-tv-playstore',
            'android-tv',
            'linux-x64',
            'linux-arm64',
            'windows',
            'macos',
            'ios',
        ]:
            self.assertIn(f'"target":"{target}"', WORKFLOW)

    def test_version_comes_from_cocogitto_tagged_pubspec(self):
        self.assertIn('tag $TAG does not match pubspec version', WORKFLOW)
        self.assertIn('pubspec.yaml has no build number; cocogitto bump hook did not run', WORKFLOW)
        self.assertIn('tag $TAG is not on a cocogitto version commit', WORKFLOW)
        self.assertIn('chore(version): v$VERSION', WORKFLOW)
        self.assertNotIn('stamp-ci-version.sh', WORKFLOW)
        self.assertNotIn('github.run_number }}" >> "$GITHUB_OUTPUT"', WORKFLOW)

    def test_nightly_and_merge_request_builds_are_removed(self):
        lowered = WORKFLOW.lower()
        self.assertNotIn('nightly', lowered)
        self.assertNotIn('merge_request', lowered)
        self.assertNotIn('mr_dart_defines', lowered)

    def test_server_release_matrix_contains_linux_windows_and_macos_on_x86_and_arm(self):
        for target, os_name, rust_target in [
            ('linux-x86_64', 'ubuntu-latest', 'x86_64-unknown-linux-gnu'),
            ('linux-aarch64', 'ubuntu-24.04-arm', 'aarch64-unknown-linux-gnu'),
            ('windows-x86_64', 'windows-latest', 'x86_64-pc-windows-msvc'),
            ('windows-aarch64', 'windows-11-arm', 'aarch64-pc-windows-msvc'),
            ('macos-x86_64', 'macos-15-intel', 'x86_64-apple-darwin'),
            ('macos-aarch64', 'macos-15', 'aarch64-apple-darwin'),
        ]:
            self.assertIn(f'target: {target}', WORKFLOW)
            self.assertIn(f'os: {os_name}', WORKFLOW)
            self.assertIn(f'rust_target: {rust_target}', WORKFLOW)

    def test_server_release_is_versioned_packaged_and_required(self):
        self.assertIn('server-build:', WORKFLOW)
        self.assertIn('server/Cargo.toml version $VERSION does not match pubspec version $APP_VERSION', WORKFLOW)
        self.assertIn('cargo build --release --locked --target "${{ matrix.rust_target }}" --manifest-path server/Cargo.toml', WORKFLOW)
        self.assertIn('artifact="doudou-server-${{ matrix.target }}-${VERSION}-${BUILD_DATE}.zip"', WORKFLOW)
        self.assertIn('name: doudou-server-${{ matrix.target }}', WORKFLOW)
        self.assertIn('needs: [build, server-build]', WORKFLOW)
        self.assertIn("needs.server-build.result == 'success'", WORKFLOW)

    def test_changelog_uses_cocogitto_separator_format(self):
        changelog = (ROOT / 'CHANGELOG.md').read_text(encoding='utf-8')
        self.assertRegex(changelog, r'\n- - -\n## ')

    def test_checksums_are_uploaded_with_release_assets(self):
        checksum_step = WORKFLOW.split('name: Generate SHA256 checksums', 1)[1].split('name:', 1)[0]
        self.assertIn('cp ../SHA256SUMS.txt .', checksum_step)
        self.assertIn('release-assets/*', WORKFLOW)

    def test_release_uses_changelog_notes_and_gitlab_sync_verifier(self):
        self.assertIn('bash scripts/build-release-notes.sh', WORKFLOW)
        self.assertIn('--notes-file release-notes.md', WORKFLOW)
        self.assertIn('bash scripts/sync-gitlab-release.sh', WORKFLOW)
        self.assertIn('RELEASE_TAG: ${{ needs.release.outputs.release_tag }}', WORKFLOW)
        self.assertIn('GITHUB_RUN_ID: ${{ github.run_id }}', WORKFLOW)
        self.assertNotIn('softprops/action-gh-release', WORKFLOW)


if __name__ == '__main__':
    unittest.main()
