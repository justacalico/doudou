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

    def test_server_docker_builds_amd64_and_arm64_then_publishes_multiarch_index(self):
        build = (ROOT / 'scripts/build-docker-server.sh').read_text(encoding='utf-8')
        self.assertIn('build_platform linux/amd64 x86_64-unknown-linux-gnu amd64', build)
        self.assertIn('build_platform linux/arm64 aarch64-unknown-linux-gnu arm64', build)
        self.assertIn('--custom-platform "$platform"', build)
        self.assertIn('--build-arg "SERVER_TARGET=$rust_target"', build)
        self.assertIn('$CI_COMMIT_TAG-$arch', build)

        publish = (ROOT / 'scripts/publish-docker-server-manifest.sh').read_text(encoding='utf-8')
        self.assertIn('crane" index append --docker-empty-base', publish)
        self.assertIn('-m "$image:$CI_COMMIT_TAG-amd64"', publish)
        self.assertIn('-m "$image:$CI_COMMIT_TAG-arm64"', publish)
        self.assertIn('publish_index "$CI_COMMIT_TAG"', publish)
        self.assertIn('publish_index latest', publish)
        self.assertIn('"architecture":"amd64","os":"linux"', publish)
        self.assertIn('"architecture":"arm64","os":"linux"', publish)
        self.assertIn('0ab7a1d6932a213aed964ce97666c3077fe691c8606413674a8b3e0b9ec4cda0', publish)
        self.assertIn('898c0cff975f898a33e8c4580bdafb0e7c02c7faa33374e946762f97c4ab7110', publish)

        self.assertIn('docker-server-manifest:', CI)
        self.assertIn('needs: [docker-server]', CI)
        self.assertIn('bash scripts/publish-docker-server-manifest.sh', CI)

    def test_server_dockerfile_cross_compiles_and_runtime_stage_has_no_commands(self):
        dockerfile = (ROOT / 'Dockerfile.server').read_text(encoding='utf-8')
        self.assertIn('FROM rust:bookworm@sha256:09ae79af6464551505336fd6339fc5bfb5219bfac2ce6e744c4ddd11ab01ea6f AS build-amd64', dockerfile)
        self.assertIn('ARG SERVER_TARGET=x86_64-unknown-linux-gnu', dockerfile)
        self.assertIn('cargo build --release --locked --target "$SERVER_TARGET"', dockerfile)
        self.assertIn('gcc-aarch64-linux-gnu libc6-dev-arm64-cross', dockerfile)
        runtime = dockerfile.split('FROM debian:bookworm-slim', 1)[1]
        self.assertNotIn('\nRUN ', runtime)
        self.assertIn('USER 10001', runtime)

    def test_nightly_is_removed(self):
        self.assertNotIn('nightly', CI.lower())


if __name__ == '__main__':
    unittest.main()
