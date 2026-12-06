## 更正：评审证据有一处不成立（结论仍成立，但理由不同）

评审正文说 `AppThemeModePresentation` 扩展「在 `lib/` 里只有这一处声明，
没有任何调用方」，这一条在复核时**被源码推翻**。

实际的生产调用方在 `lib/core/theme/theme_bloc.dart:63`：

```dart
ThemeMode get themeMode => switch (state.mode) {
      AppThemeMode.system => ThemeMode.system,
      AppThemeMode.light => ThemeMode.light,
      AppThemeMode.dark => ThemeMode.dark,
    };
```

也就是说，`ThemeBloc` **确实**把 `AppThemeMode` 转成 `ThemeMode`，只是它
没有调用这个扩展，而是自己写了一份 switch。评审正文自己也提到了
`theme_bloc.dart:60` 的 `(await _store.load()).themeMode`，却把那里读到的
`ThemeState.themeMode`（另一个同名字段）当成了扩展的等价物——两者不是同一
个东西：`ThemeState.themeMode` 已经是 `ThemeMode` 了，`AppThemeMode` 到
`ThemeMode` 的那次转换恰恰发生在 `ThemeBloc` 内部。

所以「没有生产调用方」这个前提是错的；错的是**转换写了两遍**。

### 实际采取的修复

没有删扩展（那会让 `ThemeBloc` 里那份转换成为唯一一份、扩展彻底无用），
而是让生产代码真的用它：`ThemeBloc` 的 `themeMode` getter 改为通过扩展
取 `ThemeMode`，扩展从「只被测试用」变成「被生产代码用」。

这同时消掉了评审指出的第二个问题：`AppThemeModePresentation.themeMode`
与 `ThemeState.themeMode` 两个同名 getter 并存、容易看错的问题，现在只剩
一个转换点。

### 关于验收标准

- [x] 扩展有生产调用方（`lib/core/theme/theme_bloc.dart`）
- [ ] `flutter analyze --fatal-infos` 与 `flutter test` 全绿 —— 待 CI 结果

评审正文的原始结论保留在这里作为记录。
