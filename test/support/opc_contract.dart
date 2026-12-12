import 'dart:convert';
import 'dart:typed_data';

import 'package:belog/core/archive/zip_archive.dart';
import 'package:belog/core/config/app_limits.dart';

/// A structural problem in an OPC package: the half of `.docx` that decides
/// whether a word processor opens the file or reports it as corrupt.
///
/// [kind] is stable text a test asserts on, because "the audit found something"
/// without saying which rule fired is not a failure anybody can act on.
final class OpcProblem {
  const OpcProblem(this.kind, this.detail);

  /// Which rule was broken.
  final String kind;

  /// Which part, and against what.
  final String detail;

  @override
  String toString() => '$kind: $detail';

  @override
  bool operator ==(Object other) =>
      other is OpcProblem && other.kind == kind && other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, detail);
}

/// The part every OPC package must have, and the only one that is not itself
/// addressed by a content type.
const String opcContentTypesPart = '[Content_Types].xml';

/// Audits [bytes] as an Open Packaging Convention package.
///
/// A `.docx` is two things at once: a ZIP, and a set of parts that have to be able
/// to *find each other*. Nothing in the app checks the second half. A part missing a
/// content type, a relationship pointing at a part that is not in the package, or an
/// `r:id` no `.rels` declares produces a file that opens as "the content is
/// problematic" in Word with nothing in our own tests turned red - and that failure
/// arrives months later in somebody else's hands, which is the worst place for it.
///
/// The rules are the ones ECMA-376 Part 2 makes load-bearing, cross-checked against
/// packages that are known to open (one saved by Word, one written by pandoc):
///
/// 1. every part is addressed by an `Override` or by a `Default` for its extension;
/// 2. every `Override`'s `PartName` is absolute (a leading `/`);
/// 3. the root relationships name exactly one `officeDocument`, and it resolves;
/// 4. every relationship `Target` that is not an external URI resolves to a part;
/// 5. every `r:id` a part references is declared in that part's own `.rels`;
/// 6. a relationship whose `Target` carries a URI scheme says `TargetMode="External"`,
///    and one marked `External` does not name a part that is inside the package.
///
/// Not a rule: which parts *should* exist. A minimal package and a Word-saved one
/// differ by ten parts (`word/settings.xml`, a theme, `docProps/app.xml`) and both
/// open, so the set is the writer's business and is pinned beside it; this file only
/// checks that whatever set is shipped is self-consistent.
///
/// Reading the container is [ZipArchive]'s job, and this helper is that reader's
/// second consumer - which is why it lives with `core/archive`: an audit of a package
/// has to trust the directory it is walking, and the alternative was a second,
/// weaker ZIP parser in the tests that could disagree with the production one.
List<OpcProblem> auditOpcPackage(Uint8List bytes) {
  final archive = ZipArchive.parse(bytes, maxEntries: AppLimits.zipMaxEntries);
  final parts = <String, String>{};
  for (final entry in archive.entries) {
    parts[entry.name] = utf8.decode(
      archive.read(entry, maxBytes: AppLimits.localLibraryImportMaxBytes),
      allowMalformed: true,
    );
  }
  final problems = <OpcProblem>[];

  final types = parts[opcContentTypesPart];
  if (types == null) {
    return [
      OpcProblem(
        'contentTypesAbsent',
        'the package has no $opcContentTypesPart, so no part has a type',
      ),
    ];
  }

  final defaults = <String>{
    for (final match in _defaultExtension.allMatches(types))
      match.group(1)!.toLowerCase(),
  };
  final overrides = <String>[
    for (final match in _overridePartName.allMatches(types)) match.group(1)!,
  ];
  for (final name in overrides) {
    if (!name.startsWith('/')) {
      problems.add(
        OpcProblem(
          'badPartName',
          '$opcContentTypesPart addresses "$name", which is not absolute',
        ),
      );
    }
  }
  final addressed = overrides.where((name) => name.startsWith('/')).toSet();
  for (final part in parts.keys) {
    if (part == opcContentTypesPart) continue;
    final extension = part.contains('.')
        ? part.substring(part.lastIndexOf('.') + 1).toLowerCase()
        : '';
    if (addressed.contains('/$part') || defaults.contains(extension)) continue;
    problems.add(
      OpcProblem(
        'missingContentType',
        '"$part" is addressed by no Override and no Default covers '
            '"$extension"',
      ),
    );
  }

  // Package-level relationships: the entry point lives here, and a package whose
  // root does not name one document has nothing for a reader to open.
  final root = _relationships(parts, '_rels/.rels');
  final officeDocuments = root
      .where((rel) => rel.type.endsWith('/officeDocument'))
      .toList();
  if (officeDocuments.length != 1) {
    problems.add(
      OpcProblem(
        'officeDocumentCount',
        'the root relationships declare ${officeDocuments.length} officeDocument '
            'entries, and a document needs exactly one',
      ),
    );
  }

  // Every `r:id` a part uses has to be declared by the `.rels` beside it.
  for (final entry in parts.entries) {
    if (!entry.key.endsWith('.xml') || entry.key.endsWith('.rels')) continue;
    final referenced = _referencesInside(entry.value);
    if (referenced.isEmpty) continue;
    final folder = entry.key.contains('/')
        ? entry.key.substring(0, entry.key.lastIndexOf('/') + 1)
        : '';
    final fileName = entry.key.substring(folder.length);
    final relFile = '${folder}_rels/$fileName.rels';
    final declared = _relationships(parts, relFile);
    if (declared.isEmpty) {
      problems.add(
        OpcProblem(
          'relationshipsAbsent',
          '"${entry.key}" references ${referenced.length} relationship id(s) but '
              '"$relFile" is not in the package',
        ),
      );
      continue;
    }
    final ids = declared.map((rel) => rel.id).toSet();
    for (final id in referenced.difference(ids)) {
      problems.add(
        OpcProblem(
          'danglingReference',
          '"${entry.key}" uses $id, which "$relFile" never declares',
        ),
      );
    }
  }

  // Every relationship, wherever it lives, has to reach something that is there.
  for (final entry in parts.entries) {
    if (!entry.key.endsWith('.rels')) continue;
    for (final rel in _parseRelationships(entry.value)) {
      if (rel.external) {
        // A relative Target with TargetMode="External" is legal - it means "a file
        // next to this one, outside the package". What is not legal is pointing
        // outside at a name that *is* inside: the reader is told to go somewhere
        // other than the part that is sitting there.
        if (!rel.target.contains(':') &&
            _resolves(entry.key, rel.target, parts.keys)) {
          problems.add(
            OpcProblem(
              'externalShadowsPart',
              '"${entry.key}" marks ${rel.id} External, yet "${rel.target}" is a '
                  'part of this package',
            ),
          );
        }
        continue;
      }
      // An absolute URI in a Target is external by definition; leaving off the
      // attribute makes a reader look for the part inside the package instead.
      if (rel.target.contains(':')) {
        problems.add(
          OpcProblem(
            'externalWithoutTargetMode',
            '"${entry.key}" points ${rel.id} at the URI "${rel.target}" without '
                'TargetMode="External"',
          ),
        );
        continue;
      }
      if (!_resolves(entry.key, rel.target, parts.keys)) {
        problems.add(
          OpcProblem(
            'unresolvableTarget',
            '"${entry.key}" points ${rel.id} at "${rel.target}", which is not a '
                'part of the package',
          ),
        );
      }
    }
  }

  return problems;
}

/// The relationships declared in [name], or none if that part is absent.
List<_Rel> _relationships(Map<String, String> parts, String name) {
  final body = parts[name];
  if (body == null) return const [];
  return _parseRelationships(body);
}

/// Attribute-by-name, in any order: a relationship written by another tool puts
/// `TargetMode` before `Target`, and a parser that assumes an order stops seeing it.
List<_Rel> _parseRelationships(String xml) {
  return [
    for (final element in _relationshipElement.allMatches(xml))
      () {
        final attributes = <String, String>{};
        for (final pair in _attribute.allMatches(element.group(1)!)) {
          attributes[pair.group(1)!] = pair.group(2)!;
        }
        return _Rel(
          id: attributes['Id'] ?? '',
          type: attributes['Type'] ?? '',
          target: attributes['Target'] ?? '',
          external: attributes['TargetMode'] == 'External',
        );
      }(),
  ];
}

/// Resolves a relationship [target] the way OPC does: relative to the folder of the
/// part the relationship belongs to, with `../` meaning what it says.
///
/// [relFile] is the `.rels` the target was read from, and its own `_rels/` step is
/// not part of the base - `_rels/.rels` sits at the package root, and
/// `word/_rels/document.xml.rels` is relative to `word/`.
bool _resolves(String relFile, String target, Iterable<String> parts) {
  final owned = relFile.substring(0, relFile.lastIndexOf('/') + 1);
  final folder = owned.endsWith('_rels/')
      ? owned.substring(0, owned.length - '_rels/'.length)
      : owned;
  // The folder the target is relative to is already on the path, so a leading
  // `..` pops it - `../customXml/item1.xml` from `word/_rels/` is a thing Word
  // itself writes, and a resolver that only strips `..` from the target's own
  // segments reports it as unresolvable.
  final stack = folder
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList();
  for (final segment in target.split('/')) {
    if (segment == '..') {
      // With nothing left to pop the target escapes the package root, and OPC
      // part names are all inside the package.
      if (stack.isEmpty) return false;
      stack.removeLast();
      continue;
    }
    if (segment.isEmpty || segment == '.') continue;
    stack.add(segment);
  }
  if (stack.isEmpty) return false;
  return parts.contains(stack.join('/'));
}

final RegExp _defaultExtension = RegExp(r'<Default\s+[^>]*Extension="([^"]+)"');
final RegExp _overridePartName = RegExp(r'<Override\s+[^>]*PartName="([^"]+)"');
final RegExp _relationshipElement = RegExp(r'<Relationship\s+([^>]*?)/?>');
final RegExp _attribute = RegExp(r'(\w+)\s*=\s*"([^"]*)"');

/// The relationship ids a part uses, taken from inside its tags only.
///
/// Scanning the whole document would read an author's own prose as a relationship:
/// a code block about this very format can contain `r:id="rId1"`, and text nodes are
/// not quoted-escaped (`_escape` leaves `"` alone), so it would match. Tags are
/// unambiguous because `&lt;` cannot start one.
Set<String> _referencesInside(String xml) {
  return {
    for (final tag in _tag.allMatches(xml))
      for (final match in _referencedIds.allMatches(tag.group(0)!))
        match.group(1)!,
  };
}

/// Any element or self-closing tag. Comments and processing instructions are not
/// matched, and neither should be: nothing inside them is an attribute.
final RegExp _tag = RegExp(r'<[^>]+>');

/// Every relationship the OOXML vocabularies use to point at another part: `r:id`
/// is the general form, `r:embed` carries an image, `r:link` references one without
/// copying it into the package.
final RegExp _referencedIds = RegExp(r'\br:(?:id|embed|link)="([^"]+)"');

class _Rel {
  const _Rel({
    required this.id,
    required this.type,
    required this.target,
    required this.external,
  });

  final String id;
  final String type;
  final String target;
  final bool external;
}
