/// The screens that carry a structural golden (#443).
///
/// This list is the one place that says which screens are covered. The
/// golden test walks it, and `test/unit/core/docs_contract_test.dart` checks
/// that `docs/visual-acceptance.md` says the same thing: a screen added here
/// without a line in the document - or a line in the document without a
/// screen here - is a red test rather than a quiet drift.
///
/// The five screens are the ones `docs/visual-acceptance.md` lists as the
/// core of the app. The issue that asked for this layer (#443) suggested a
/// different set - Feed, Reader, Comments, Editor, Profile - and the
/// document won, for two reasons: it is the document the acceptance
/// criteria point at, and its list is the one the persona sweep already
/// opens, so a golden and a sweep can be read side by side. The
/// reconciliation is written down in that document rather than left to a
/// reader of the issue.
library;

import 'package:belog/router/route_paths.dart';

/// One screen of the app that a structural golden is taken on.
class StructuralGoldenScreen {
  const StructuralGoldenScreen({
    required this.name,
    required this.route,
    required this.signedIn,
    required this.title,
  });

  /// The golden's name. The baseline is `test/goldens/<name>.structure.txt`
  /// and the capture CI uploads is its twin under `build/reports/`.
  final String name;

  /// Where the app opens this screen.
  final String route;

  /// Whether the screen needs an account to open.
  final bool signedIn;

  /// What the screen is, in the words the acceptance document uses.
  final String title;
}

/// The slug the reader screen is opened with.
///
/// The slug is part of the route, so it is part of the screen: a golden that
/// opened a different article would be a golden of a different screen.
const String structuralGoldenArticleSlug = 'night-city';

/// The five screens the structural goldens are taken on.
final List<StructuralGoldenScreen> structuralGoldenScreens =
    <StructuralGoldenScreen>[
      const StructuralGoldenScreen(
        name: 'feed',
        route: RoutePaths.feed,
        signedIn: false,
        title: '首页（列表）',
      ),
      StructuralGoldenScreen(
        name: 'article',
        route: RoutePaths.view(structuralGoldenArticleSlug),
        signedIn: false,
        title: '阅读页',
      ),
      const StructuralGoldenScreen(
        name: 'login',
        route: RoutePaths.login,
        signedIn: false,
        title: '认证表单',
      ),
      const StructuralGoldenScreen(
        name: 'profile',
        route: RoutePaths.profile,
        signedIn: true,
        title: '个人中心',
      ),
      StructuralGoldenScreen(
        name: 'author',
        route: RoutePaths.author('author'),
        signedIn: false,
        title: '作者主页',
      ),
    ];
