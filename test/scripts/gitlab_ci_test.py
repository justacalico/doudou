from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
CI = (ROOT / '.gitlab-ci.yml').read_text(encoding='utf-8')


class GitLabCiTest(unittest.TestCase):
    def test_manual_release_and_mr_build_entry_points_are_removed(self):
        for removed in [
            'spec:\n  inputs:',
            'build_all',
            'create_release',
            'github-dispatch:',
            'github-mr-build:',
            'trigger-github-build.sh',
            'CI_PIPELINE_SOURCE == "web"',
        ]:
            self.assertNotIn(removed, CI)

    def test_auto_release_uses_cocogitto_on_main(self):
        self.assertIn('auto-release:', CI)
        self.assertIn('resource_group: auto-release', CI)
        self.assertIn('COCOGITTO_VERSION: "7.0.0"', CI)
        self.assertIn('bash scripts/auto-release.sh', CI)
        self.assertIn('./scripts/bump-version.sh {{version}}', (ROOT / 'cog.toml').read_text(encoding='utf-8'))
        cog_config = (ROOT / 'cog.toml').read_text(encoding='utf-8')
        self.assertIn('tag_prefix = "v"', cog_config)
        self.assertIn('from_latest_tag = true', cog_config)

    def test_release_sync_contains_changelog_notes(self):
        self.assertIn('github-release-sync:', CI)
        self.assertIn('bash scripts/sync-from-github.sh', CI)
        sync = (ROOT / 'scripts/sync-from-github.sh').read_text(encoding='utf-8')
        self.assertIn('--notes-file release-notes.md', sync)
        self.assertIn('build-release-notes.sh', sync)
        self.assertIn('does not contain the generated changelog notes', sync)

    def test_landing_pages_and_tests_are_static(self):
        self.assertIn('python3 -m unittest landing/test_static_landing.py', CI)
        self.assertIn('cp landing/index.html landing/styles.css landing/app.js public/', CI)
        self.assertNotIn('flutter build web', CI)
        self.assertNotIn('cd landing\n    - flutter pub get', CI)

    def test_targets_only_build_for_tags(self):
        self.assertIn('docker-server:', CI)
        docker_section = CI.split('docker-server:', 1)[1].split('pages:', 1)[0]
        self.assertIn('$CI_PIPELINE_SOURCE == "push" && $CI_COMMIT_TAG', docker_section)
        self.assertNotIn('$CI_COMMIT_BRANCH == $CI_DEFAULT_BRANCH', docker_section)

    def test_nightly_is_removed(self):
        self.assertNotIn('nightly', CI.lower())


if __name__ == '__main__':
    unittest.main()
