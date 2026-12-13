#!/usr/bin/env python3
"""Keep a platform's CocoaPods integration whole, or absent (#467 follow-up).

On 2026-12-12 the `macos native runner / debug compile` job went red inside
`pod install`, twice, with two different network errors:

    Cloning spec repo `trunk` from `https://cdn.cocoapods.org/`
    fatal: repository 'https://cdn.cocoapods.org/' not found

Nothing in the diff touched macOS. What made that step exist at all was a
`macos/Podfile` left over from an older `flutter create` template — a file that
links no pod and never had: `macos/Runner.xcworkspace` references only
`Runner.xcodeproj`, `Runner.xcodeproj/project.pbxproj` has no `Pods` reference,
and no `Podfile.lock` was ever committed. Yet its presence alone forces the
build through CocoaPods, because `processPodsIfNeeded`
(`packages/flutter_tools/lib/src/macos/cocoapod_utils.dart`) skips pod work
only when the project uses Swift Package Manager *and the Podfile does not
exist*:

    if (xcodeProject.usesSwiftPackageManager &&
        !xcodeProject.podfile.existsSync() &&
        !forceCocoapodsOnly) {
      return;
    }

So a cold runner clones a spec repository the build does not need, and a
transient failure in that clone is reported as a compile failure of the commit.
Flutter says the same thing in the job's own log — "All plugins found for macos
are Swift Packages, but your project still has CocoaPods integration… Removing
CocoaPods integration will improve the project's build time." The 3.47.8
template agrees: `templates/app/macos.tmpl` ships no `Podfile`, and its
`Flutter/Flutter-{Debug,Release}.xcconfig` contain only
`#include "ephemeral/Flutter-Generated.xcconfig"`.

iOS is the opposite case and stays as it is: `ios/Podfile`, `ios/Podfile.lock`,
the `group:Pods/Pods.xcodeproj` workspace reference and 42 `Pods` mentions in
its `project.pbxproj` are all committed, so its `pod install` is the build
fetching dependencies it really links.

Two rules, one per direction of the same mistake:

C1 - a tracked `Podfile` implies an integration that is committed with it:
     `Podfile.lock` beside it, and a `Pods.xcodeproj` reference in the platform's
     `.xcworkspace/contents.xcworkspacedata`. `pod install` writes both, so a
     Podfile without them is a declaration of a dependency manager the project
     never adopted.
C2 - a `Pods/Target Support Files/...` include in a platform's Flutter xcconfigs
     implies a Podfile, because that is the file `pod install` generates. Without
     one the include is dead, and it is the half of the integration that makes
     `flutter build` keep looking for Pods.

`**/Pods/` in `macos/.gitignore` is deliberately *not* a violation: the current
template still ships that line, and it costs nothing.
"""

from __future__ import annotations

import sys
from pathlib import Path

# The platforms whose native project lives in one directory with these names.
PODS_INCLUDE = 'Pods/Target Support Files'
PODS_WORKSPACE_REF = 'Pods.xcodeproj'


def flutter_platforms(root: Path) -> list[Path]:
    """Platform directories that hold an Xcode project, newest template first."""
    names = ['ios', 'macos']
    found = [Path(name) for name in names if (root / name / 'Runner.xcodeproj').is_dir()]
    if found:
        return found
    # A scratch fixture may name its platform directory anything; take every
    # first-level directory that carries a Runner.xcodeproj.
    return [
        path.relative_to(root)
        for path in sorted(root.glob('*/Runner.xcodeproj'))
        if path.parent != root
    ]


def xcconfig_files(root: Path, platform: Path) -> list[Path]:
    flutter = root / platform / 'Flutter'
    if not flutter.is_dir():
        return []
    names = ['Debug.xcconfig', 'Release.xcconfig', 'Flutter-Debug.xcconfig', 'Flutter-Release.xcconfig']
    return [flutter / name for name in names if (flutter / name).is_file()]


def check(root: Path) -> list[str]:
    violations: list[str] = []
    for platform in flutter_platforms(root):
        podfile = root / platform / 'Podfile'
        workspace = root / platform / 'Runner.xcworkspace' / 'contents.xcworkspacedata'
        configs = xcconfig_files(root, platform)
        includes_pods = any(
            PODS_INCLUDE in config.read_text(encoding='utf-8') for config in configs
        )

        if podfile.is_file():
            if not (root / platform / 'Podfile.lock').is_file():
                violations.append(
                    f'{platform}/Podfile: no Podfile.lock beside it. The Podfile is '
                    'what makes `flutter build` run `pod install`, which on a cold '
                    'runner clones the CocoaPods spec repo over the network; with no '
                    'committed lock there is nothing here that the install produced, '
                    'so the build pays that cost and links nothing. Either commit the '
                    'integration or delete the Podfile.'
                )
            if not workspace.is_file() or PODS_WORKSPACE_REF not in workspace.read_text(
                encoding='utf-8'
            ):
                violations.append(
                    f'{platform}/Podfile: {platform}/Runner.xcworkspace does not '
                    f'reference Pods.xcodeproj, so nothing the Podfile installs is '
                    'linked into the app. Delete the Podfile and the Pods includes, '
                    'and let Swift Package Manager provide the plugins.'
                )
        elif includes_pods:
            names = ', '.join(str(config.relative_to(root)) for config in configs if PODS_INCLUDE in config.read_text(encoding='utf-8'))
            violations.append(
                f'{names}: include a Pods xcconfig but {platform}/Podfile does not '
                'exist, so nothing ever generates that file. A leftover `#include?` '
                'keeps the project reading as CocoaPods-integrated.'
            )
    return violations


def main(argv: list[str]) -> int:
    root = Path('.')
    if len(argv) > 1:
        if argv[1] != '--root' or len(argv) != 3:
            print('Usage: check_cocoapods_integration.py [--root DIRECTORY]', file=sys.stderr)
            return 2
        root = Path(argv[2])
    violations = check(root)
    for violation in violations:
        print(violation, file=sys.stderr)
    if violations:
        print(f'{len(violations)} CocoaPods-integration violation(s).', file=sys.stderr)
        return 1
    print('Every tracked Podfile is committed with its integration; no orphan Pods include.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv))
