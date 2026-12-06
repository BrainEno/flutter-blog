## 更正：评审证据有一处不成立（修复已在本 PR 完成）

评审正文说「这两个页面没有使用 `app_router.dart` 里的任何符号」，这一条在
复核时**被源码推翻**。实际使用情况是：

- `lib/features/blog/presentation/pages/saved_blogs_page.dart:62,68`
  → `savedRouteObserver.subscribe(this, route)` / `.unsubscribe(this)`
- `lib/features/user/presentation/pages/reading_history_page.dart:80,86`
  → `profileRouteObserver.subscribe(this, route)` / `.unsubscribe(this)`

四个 `RouteObserver` 当时就定义在 `lib/router/app_router.dart` 里，所以这两条
import **不是**无用 import。评审时逐个核对了路由表里的顶层声明清单
（`rootNavigatorKey`、`AppRouterHandle`、`createAppRouter`、各 `*Route()`），
但漏掉了同一文件里的 `RouteObserver` —— 清单本身不完整，是漏检而不是错误。

环是真的：路由表 → 页面 → 路由表。问题出在**观察者的家放错了**，而不是
import 多余。

### 实际采取的修复

没有删 import（删了会编译不过），而是把四个观察者搬到它们本该在的地方：

- 新增 `lib/router/route_observers.dart`，定义
  `rootRouteObserver` / `feedRouteObserver` / `savedRouteObserver` /
  `profileRouteObserver`；
- `lib/router/app_router.dart` 改为导入该文件，路由表不再自己定义观察者；
- 两个页面改为导入 `lib/router/route_observers.dart`。

依赖方向因此变成「路由表 → 页面」单向，环消失，两个页面也不再依赖路由表
里的任何符号。观察者仍然是共享实例，所以订阅/退订的行为一个字没改。

### 关于验收标准

- [x] 两个页面不再 import `router/app_router.dart`（成立，但原因是观察者
      搬家，不是因为 import 无用）
- [x] `lib/` 的 import 图里不再有 `app_router.dart` 与页面构成的环
- [x] 有一条 CI 检查能挡住「页面导入路由表」以及其它未使用 import ——
      `tool/ci/check_dart_imports.py` 检查整个 `lib/` 与 `test/` 的 import
      图，既报环也报没人读的 import
- [ ] `flutter analyze --fatal-infos` 与 `flutter test` 全绿 —— 待 CI 结果

评审正文的原始结论保留在这里作为记录。
