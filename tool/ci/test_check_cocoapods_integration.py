"""Fixtures for the CocoaPods integration contract.

The mistake this gate caught is invisible in a diff: `macos/Podfile` was a
template leftover that no build setting read, and the only symptom was the
macOS compile job occasionally going red inside `pod install`, on a network
fetch that the build did not need. That is easy to re-introduce — running an
old `flutter create` over the tree, or "restoring" the deleted Podfile to make
a local build quiet — so both directions need a fixture:

* a platform that never adopted CocoaPods passes, with no Podfile and no Pods
  include;
* a platform that really did adopt it passes, and keeps passing when someone
  deletes only the xcconfig include;
* a bare Podfile fails, naming both halves it left missing;
* a Podfile with a lock but no workspace reference fails on the workspace alone;
* an orphan Pods include fails without a Podfile.

They build scratch trees rather than reading only the real one, so the gate is
shown to bite; the real tree is asserted too, because that is the state the
incident was about.
"""

from __future__ import annotations

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import check_cocoapods_integration as checker

WORKSPACE_NO_PODS = """<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "group:Runner.xcodeproj">
   </FileRef>
</Workspace>
"""

WORKSPACE_WITH_PODS = """<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "group:Runner.xcodeproj">
   </FileRef>
   <FileRef
      location = "group:Pods/Pods.xcodeproj">
   </FileRef>
</Workspace>
"""

SPM_ONLY_CONFIG = '#include "ephemeral/Flutter-Generated.xcconfig"\n'
PODS_CONFIG = (
    '#include? "Pods/Target Support Files/Pods-Runner/Pods-Runner.debug.xcconfig"\n'
    '#include "ephemeral/Flutter-Generated.xcconfig"\n'
)


def make_platform(
    root: Path,
    platform: str,
    *,
    podfile: bool,
    lock: bool = False,
    workspace: str = WORKSPACE_NO_PODS,
    config: str = SPM_ONLY_CONFIG,
    ios_style: bool = False,
) -> None:
    """Write a platform directory shaped like a Flutter project's."""
    native = root / platform
    (native / 'Runner.xcodeproj').mkdir(parents=True, exist_ok=True)
    (native / 'Runner.xcworkspace').mkdir(parents=True, exist_ok=True)
    (native / 'Runner.xcworkspace' / 'contents.xcworkspacedata').write_text(
        workspace, encoding='utf-8'
    )
    flutter = native / 'Flutter'
    flutter.mkdir(parents=True, exist_ok=True)
    names = (
        ('Debug.xcconfig', 'Release.xcconfig')
        if ios_style
        else ('Flutter-Debug.xcconfig', 'Flutter-Release.xcconfig')
    )
    for name in names:
        body = config
        if ios_style and name == 'Release.xcconfig':
            body = body.replace('debug', 'release')
        (flutter / name).write_text(body, encoding='utf-8')
    if podfile:
        (native / 'Podfile').write_text('platform :ios, "13.0"\n', encoding='utf-8')
        if lock:
            (native / 'Podfile.lock').write_text('PODS: []\n', encoding='utf-8')


class CocoaPodsIntegrationTests(unittest.TestCase):
    def check(self, **kwargs) -> list[str]:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            make_platform(root, **kwargs)
            return checker.check(root)

    def test_the_repository_itself_is_clean(self) -> None:
        root = Path(checker.__file__).resolve().parents[2]
        self.assertEqual(checker.check(root), [])

    def test_platforms_are_discovered_from_the_runner_project(self) -> None:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            make_platform(root, 'ios', podfile=True, lock=True, workspace=WORKSPACE_WITH_PODS,
                          config=PODS_CONFIG, ios_style=True)
            make_platform(root, 'macos', podfile=False)
            (root / 'linux').mkdir()
            self.assertEqual([str(p) for p in checker.flutter_platforms(root)], ['ios', 'macos'])

    def test_swift_package_only_platform_passes(self) -> None:
        self.assertEqual(self.check(platform='macos', podfile=False), [])

    def test_integrated_platform_passes(self) -> None:
        self.assertEqual(
            self.check(
                platform='ios',
                podfile=True,
                lock=True,
                workspace=WORKSPACE_WITH_PODS,
                config=PODS_CONFIG,
                ios_style=True,
            ),
            [],
        )

    def test_bare_podfile_is_refused(self) -> None:
        violations = self.check(platform='macos', podfile=True)
        self.assertEqual(len(violations), 2)
        self.assertTrue(all(v.startswith('macos/Podfile:') for v in violations))
        self.assertIn('no Podfile.lock beside it', violations[0])
        self.assertIn('does not reference Pods.xcodeproj', violations[1])

    def test_podfile_with_lock_but_no_workspace_reference_is_refused(self) -> None:
        violations = self.check(platform='macos', podfile=True, lock=True)
        self.assertEqual(len(violations), 1)
        self.assertIn('Runner.xcworkspace does not reference Pods.xcodeproj', violations[0])

    def test_workspace_reference_without_podfile_passes(self) -> None:
        # Stale but harmless: with no Podfile, `flutter build` never runs
        # `pod install`, so nothing pays for the missing integration.
        self.assertEqual(
            self.check(platform='macos', podfile=False, workspace=WORKSPACE_WITH_PODS), []
        )

    def test_orphan_pods_include_is_refused(self) -> None:
        violations = self.check(platform='macos', podfile=False, config=PODS_CONFIG)
        self.assertEqual(len(violations), 1)
        self.assertIn('Flutter-Debug.xcconfig', violations[0])
        self.assertIn('macos/Podfile does not exist', violations[0])

    def test_main_reports_a_failing_tree(self) -> None:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            make_platform(root, 'macos', podfile=True)
            self.assertEqual(
                checker.main(['check_cocoapods_integration.py', '--root', str(root)]), 1
            )

    def test_main_reports_a_clean_tree(self) -> None:
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            make_platform(root, 'macos', podfile=False)
            self.assertEqual(
                checker.main(['check_cocoapods_integration.py', '--root', str(root)]), 0
            )

    def test_main_usage_error(self) -> None:
        self.assertEqual(checker.main(['check_cocoapods_integration.py', '--nope']), 2)


if __name__ == '__main__':
    unittest.main()
