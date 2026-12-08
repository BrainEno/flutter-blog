import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/source_files.dart';

/// The public module index has to describe the code that is really there
/// (#444).
///
/// `docs/architecture.md` has carried a table of "what does this repository
/// already have" since the review that produced it. The table was right and
/// it stopped nothing: three times a page re-implemented a shared component
/// the table already named - the pressable surface, the opacity ladder, the
/// account-scoped badge. Nobody ignored the table. Nobody could find it.
///
/// The table is now rendered from `docs/module-index.json`, and this test is
/// the half of the contract that runs with `flutter test`: the JSON has to
/// agree with the Dart sources, the rendered table has to agree with the
/// JSON, and every public name in the scanned directories has to be claimed
/// by an entry - or exempted with a reason.
///
/// The Python gate says the same things and runs without a Dart SDK. This
/// one runs wherever the tests run, and it reads the sources itself rather
/// than trusting what the JSON says about them.
const indexPath = 'docs/module-index.json';
const architecturePath = 'docs/architecture.md';

/// One entry of the index: a capability, the symbol that provides it, and
/// where it lives.
class _Entry {
  const _Entry({
    required this.capability,
    required this.symbol,
    required this.file,
    required this.kind,
    required this.group,
    required this.usage,
    required this.keywords,
    required this.related,
  });

  /// Reads one entry out of the decoded JSON.
  factory _Entry.fromJson(Map<String, dynamic> json) {
    return _Entry(
      capability: json['capability'] as String,
      symbol: json['symbol'] as String,
      file: json['file'] as String,
      kind: json['kind'] as String,
      group: json['group'] as String,
      usage: json['usage'] as String,
      keywords: _strings(json, 'keywords'),
      related: _strings(json, 'related'),
    );
  }

  final String capability;
  final String symbol;
  final String file;
  final String kind;
  final String group;
  final String usage;
  final List<String> keywords;
  final List<String> related;

  /// Every public name this entry is responsible for.
  List<String> get claimedNames {
    final names = <String>[symbol];
    names.addAll(related);
    return names;
  }
}

/// One exemption: a public name that is deliberately not an entry.
class _Exemption {
  const _Exemption({
    required this.symbol,
    required this.file,
    required this.reason,
  });

  factory _Exemption.fromJson(Map<String, dynamic> json) {
    return _Exemption(
      symbol: json['symbol'] as String,
      file: json['file'] as String,
      reason: json['reason'] as String,
    );
  }

  final String symbol;
  final String file;
  final String reason;
}

/// The whole index: the entries, the directories they have to account for,
/// and the exemptions.
class _Index {
  const _Index({
    required this.entries,
    required this.scannedDirectories,
    required this.exemptions,
    required this.groupOrder,
  });

  /// Reads the index from the repository.
  factory _Index.read() {
    final text = File(indexPath).readAsStringSync();
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    final rawEntries = decoded['entries'] as List<dynamic>;
    final entries = <_Entry>[];
    for (final raw in rawEntries) {
      entries.add(_Entry.fromJson(raw as Map<String, dynamic>));
    }
    final rawExemptions = decoded['exemptions'] as List<dynamic>?;
    final exemptions = <_Exemption>[];
    for (final raw in rawExemptions ?? const <dynamic>[]) {
      exemptions.add(_Exemption.fromJson(raw as Map<String, dynamic>));
    }
    return _Index(
      entries: entries,
      scannedDirectories: _strings(decoded, 'scanned_directories'),
      exemptions: exemptions,
      groupOrder: _strings(decoded, 'group_order'),
    );
  }

  final List<_Entry> entries;
  final List<String> scannedDirectories;
  final List<_Exemption> exemptions;
  final List<String> groupOrder;

  /// Every public name the entries claim.
  Set<String> get claimedNames {
    final names = <String>{};
    for (final entry in entries) {
      names.addAll(entry.claimedNames);
    }
    return names;
  }

  /// Every public name an exemption takes out of the coverage rule.
  Set<String> get exemptedNames {
    final names = <String>{};
    for (final exemption in exemptions) {
      names.add(exemption.symbol);
    }
    return names;
  }
}

/// The strings in a list, or an empty list when the key is not a list.
List<String> _strings(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List) return const <String>[];
  return value.whereType<String>().toList();
}

/// A top-level declaration: a class, an enum, an extension, a typedef.
final _classLike = RegExp(
  r'^(?:abstract\s+|sealed\s+|final\s+|base\s+|interface\s+|mixin\s+)*'
  r'(?:class|enum|extension|mixin|typedef)\s+([A-Za-z_]\w*)',
);

/// A top-level function. The return type may be generic and so may the
/// name, and the signature may run over several lines - so the pattern stops
/// at the opening parenthesis.
final _functionLike = RegExp(
  r'^(?:[A-Za-z_][\w<>,\.\?\[\]\s]*\??)\s+([a-z_]\w*)(?:<[^>]*>)?\s*\(',
);

/// A top-level constant or variable.
final _constantLike = RegExp(
  r'^(?:const|final|late\s+final|var)\s+'
  r'(?:[A-Za-z_][\w<>,\.\?\[\]\s]*\??\s+)?([A-Za-z_]\w*)\s*=',
);

/// The public names a Dart library declares at the top level.
///
/// Top level, and not "anywhere": a class member cannot be imported, so it
/// is not something the index has to account for. The braces are counted so
/// that a member is never mistaken for a declaration.
Set<String> _publicDeclarations(String source) {
  final names = <String>{};
  var depth = 0;
  for (final line in source.split('\n')) {
    final stripped = line.trim();
    if (depth == 0 && stripped.isNotEmpty && !stripped.startsWith('@')) {
      for (final pattern in [_classLike, _functionLike, _constantLike]) {
        final match = pattern.firstMatch(stripped);
        if (match != null) {
          names.add(match.group(1)!);
          break;
        }
      }
    }
    depth += '{'.allMatches(line).length;
    depth -= '}'.allMatches(line).length;
    if (depth < 0) depth = 0;
  }
  final public = <String>{};
  for (final name in names) {
    if (!name.startsWith('_')) public.add(name);
  }
  return public;
}

/// The table rows of the rendered section in the architecture document.
List<String> _renderedRows(String document) {
  final start = document.indexOf('<!-- module-index:start -->');
  final end = document.indexOf('<!-- module-index:end -->');
  if (start < 0 || end < 0 || end < start) return const <String>[];
  final section = document.substring(start, end);
  final rows = <String>[];
  for (final line in section.split('\n')) {
    if (!line.startsWith('|')) continue;
    if (line.startsWith('| ---')) continue;
    rows.add(line);
  }
  return rows;
}

void main() {
  final index = _Index.read();
  final entries = index.entries;

  test('the index holds the capabilities the acceptance criteria ask for', () {
    expect(entries.length, greaterThanOrEqualTo(10));
  });

  test('every entry names a file that exists and declares its symbol', () {
    final broken = <String>[];
    for (final entry in entries) {
      final file = File(entry.file);
      if (!file.existsSync()) {
        broken.add('${entry.symbol}: ${entry.file} does not exist');
        continue;
      }
      final declared = _publicDeclarations(file.readAsStringSync());
      for (final name in entry.claimedNames) {
        if (!declared.contains(name)) {
          broken.add('${entry.symbol}: ${entry.file} does not declare $name');
        }
      }
    }
    final message = 'not declared:\n${broken.join('\n')}';
    expect(broken, isEmpty, reason: message);
  });

  test('every public name in the scanned directories is claimed', () {
    final claimed = index.claimedNames;
    final exempted = index.exemptedNames;
    final missing = <String>[];
    for (final directory in index.scannedDirectories) {
      for (final file in dartFilesUnder(directory)) {
        final path = file.path.replaceAll('\\', '/');
        final declared = _publicDeclarations(file.readAsStringSync());
        for (final name in declared) {
          if (claimed.contains(name) || exempted.contains(name)) continue;
          missing.add('$path: $name');
        }
      }
    }
    final message = 'not claimed:\n${missing.join('\n')}';
    expect(missing, isEmpty, reason: message);
  });

  test('the rendered table agrees with the index', () {
    final document = File(architecturePath).readAsStringSync();
    final rows = _renderedRows(document);
    final entryRows = <String>[];
    for (final row in rows) {
      if (row.contains('`lib/')) entryRows.add(row);
    }
    final tableRows = entryRows.length;
    final total = entries.length;
    final reason = 'the table has $tableRows rows, the index has $total';
    expect(tableRows, total, reason: reason);

    final missing = <String>[];
    for (final entry in entries) {
      final prefix = '| ${entry.capability} | `${entry.symbol}` |';
      final file = '`${entry.file}` |';
      var found = false;
      for (final row in entryRows) {
        if (row.startsWith(prefix) && row.contains(file)) {
          found = true;
          break;
        }
      }
      if (!found) missing.add(entry.symbol);
    }
    final message = 'not in the table:\n${missing.join('\n')}';
    expect(missing, isEmpty, reason: message);
  });

  test('every entry can be searched for', () {
    final unsearchable = <String>[];
    for (final entry in entries) {
      if (entry.keywords.isEmpty) {
        unsearchable.add('${entry.symbol}: no keywords');
      }
      if (entry.usage.isEmpty) unsearchable.add('${entry.symbol}: no usage');
    }
    final message = 'not searchable:\n${unsearchable.join('\n')}';
    expect(unsearchable, isEmpty, reason: message);
  });

  test('the exemptions carry a reason', () {
    final unexplained = <String>[];
    for (final exemption in index.exemptions) {
      if (exemption.reason.trim().isEmpty) {
        unexplained.add(exemption.symbol);
      }
    }
    final message = 'no reason:\n${unexplained.join('\n')}';
    expect(unexplained, isEmpty, reason: message);
  });

  test('the group order only names groups that are used', () {
    final used = <String>{};
    for (final entry in entries) {
      used.add(entry.group);
    }
    final unused = <String>[];
    for (final group in index.groupOrder) {
      if (!used.contains(group)) unused.add(group);
    }
    final message = 'unused groups: ${unused.join(', ')}';
    expect(unused, isEmpty, reason: message);
  });

  test('the scanned directories exist', () {
    final missing = <String>[];
    for (final directory in index.scannedDirectories) {
      if (!Directory(directory).existsSync()) missing.add(directory);
    }
    final message = 'no such directory:\n${missing.join('\n')}';
    expect(missing, isEmpty, reason: message);
  });
}
