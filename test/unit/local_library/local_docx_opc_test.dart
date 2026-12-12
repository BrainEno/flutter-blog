import 'dart:typed_data';

import 'package:belog/features/local_library/domain/local_article.dart';
import 'package:belog/features/local_library/domain/local_docx_document.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/opc_contract.dart';
import '../../support/zip_builder.dart';

/// Whether a `.docx` the app writes can actually be opened.
///
/// `local_docx_test.dart` answers a different question - is the container a
/// structurally valid ZIP, checked with a reader written independently of the app's
/// own. This file answers the one that reader cannot see: do the parts **find each
/// other**. A package can be a perfect ZIP and still open as "the content is
/// problematic", because the reason Word refuses it is that `word/styles.xml` has no
/// content type, or an `r:id` in the document body names a relationship no `.rels`
/// declares, or the root relationships never point at a document at all.
///
/// Those failures were unguarded. The rules live in `test/support/opc_contract.dart`,
/// which was written against packages known to open: one saved by Word itself (its
/// own docProps part says `Microsoft Macintosh Word`) and fourteen written by pandoc,
/// all of which the audit reports as clean. That is what makes the rules about the
/// format rather than about this writer's habits. The negative fixtures below exist for the other half of that
/// honesty: an audit no test can make complain is an audit that proves nothing.
void main() {
  final t0 = DateTime.utc(2026, 6, 20, 9, 30);

  LocalArticle article({
    String id = 'local:0123456789abcdef',
    String title = '山城的季节',
    String body = '正文一段。',
  }) {
    return LocalArticle(
      id: id,
      title: title,
      body: body,
      summary: '',
      tags: const [],
      createdAt: t0,
      updatedAt: t0,
    );
  }

  Uint8List bytesFor(List<LocalArticle> articles) =>
      buildLocalLibraryDocx(articles, now: t0).bytes;

  /// The package, plus whatever this test needed to break in it.
  ///
  /// A fixture that has to look like a real Word file to be worth anything: the
  /// content types, the root relationships and the document part all agree until the
  /// test says otherwise, so the reported problem is the one being aimed at.
  Uint8List package({
    String contentTypes =
        '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/'
        'package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-'
        'package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.'
        'openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '</Types>',
    String rootRels =
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/'
        'relationships"><Relationship Id="rId1" Type="http://schemas.'
        'openxmlformats.org/officeDocument/2006/relationships/officeDocument" '
        'Target="word/document.xml"/></Relationships>',
    String document =
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/'
        '2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/'
        'relationships"><w:body><w:p/></w:body></w:document>',
    String? documentRels,
    List<ZipEntry> extraParts = const [],
    bool dropContentTypes = false,
  }) {
    return buildZip([
      if (!dropContentTypes) ZipEntry.text('[Content_Types].xml', contentTypes),
      ZipEntry.text('_rels/.rels', rootRels),
      ZipEntry.text('word/document.xml', document),
      if (documentRels != null)
        ZipEntry.text('word/_rels/document.xml.rels', documentRels),
      ...extraParts,
    ]);
  }

  group('the packages this app writes', () {
    test('a single short article is a self-consistent package', () {
      expect(auditOpcPackage(bytesFor([article()])), isEmpty);
    });

    test('every structure the mapping supports is still self-consistent', () {
      final rich = article(
        body: '''
# 一级标题

段落里有**粗体**、*斜体*和一个[链接](https://example.com/a?b=1&c=2)。

- 项目符号
  1. 嵌套的编号
- 回到第二层

> 引用一段。

| 列一 | 列二 | 列三 |
|:-----|:----:|-----:|
| 左   | 中   | 右   |

```dart
void main() {}
```

---

结尾。
''',
      );

      expect(auditOpcPackage(bytesFor([rich])), isEmpty);
    });

    test('many articles in one package do not collide on relationship ids', () {
      final many = [
        for (var i = 0; i < 8; i++)
          article(
            id: 'local:0123456789abcde${i.toRadixString(16)}',
            title: '第 $i 篇',
            body:
                '看 [这里](https://example.com/$i) 和 [那里](https://other.test/$i)。',
          ),
      ];

      expect(auditOpcPackage(bytesFor(many)), isEmpty);
    });

    test('a hyperlink is external in the relationship, not by hope', () {
      // The rule this pins: a Target that carries a scheme has to say
      // `TargetMode="External"`, or a reader resolves it as a part name inside the
      // package and finds nothing. The writer gets this right because it writes the
      // attribute next to the target - and a future media part would have to too.
      final bytes = bytesFor([article(body: '[链接](https://example.com)')]);

      expect(auditOpcPackage(bytes), isEmpty);
    });
  });

  group('the audit says so when a package is broken', () {
    test('a part no content type addresses is reported', () {
      // The shape of a real mistake: somebody adds `word/media/image.png` and
      // forgets that PNG has no `<Default>` here, so the part is untyped.
      final bytes = package(
        extraParts: [ZipEntry.text('word/media/image.png', 'PNGPNGPNG')],
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('missingContentType'),
      );
      expect(
        auditOpcPackage(bytes).single.detail,
        contains('word/media/image.png'),
      );
    });

    test('a PartName written without its leading slash is reported', () {
      final bytes = package(
        contentTypes:
            '<Types><Default Extension="rels" ContentType="text"/>'
            '<Default Extension="xml" ContentType="text"/>'
            '<Override PartName="word/document.xml" ContentType="text"/></Types>',
      );

      // Only `badPartName` fires, and that is the honest result: the part is still
      // covered by `<Default Extension="xml">`, so the addressability rule and the
      // naming rule are two separate questions.
      expect(auditOpcPackage(bytes).map((problem) => problem.kind), <String>[
        'badPartName',
      ]);
    });

    test('a package whose root points at nothing is reported', () {
      final bytes = package(
        rootRels:
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/'
            '2006/relationships"/>',
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('officeDocumentCount'),
      );
    });

    test('two documents in one package is as broken as none', () {
      final bytes = package(
        rootRels:
            '<Relationships><Relationship Id="rId1" Type="http://a/officeDocument" '
            'Target="word/document.xml"/><Relationship Id="rId2" '
            'Type="http://b/officeDocument" Target="word/document.xml"/>'
            '</Relationships>',
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('officeDocumentCount'),
      );
    });

    test('a relationship pointing at a part that is not there is reported', () {
      // The other real mistake: the part list and the relationship list are written
      // in two places, and one of them forgets the other.
      final bytes = package(
        rootRels:
            '<Relationships><Relationship Id="rId1" '
            'Type="http://a/officeDocument" Target="word/document.xml"/>'
            '<Relationship Id="rId2" Type="http://a/core-properties" '
            'Target="docProps/core.xml"/></Relationships>',
      );

      final problems = auditOpcPackage(bytes);
      expect(
        problems.map((problem) => problem.kind),
        contains('unresolvableTarget'),
      );
      expect(problems.single.detail, contains('docProps/core.xml'));
    });

    test('an r:id no .rels declares is reported', () {
      final bytes = package(
        document:
            '<w:document><w:body><w:hyperlink r:id="rId7"><w:r><w:t>x</w:t></w:r>'
            '</w:hyperlink></w:body></w:document>',
        documentRels:
            '<Relationships><Relationship Id="rId1" Type="http://a/styles" '
            'Target="styles.xml"/></Relationships>',
        extraParts: [ZipEntry.text('word/styles.xml', '<w:styles/>')],
      );

      // `styles.xml` is in the package, so the declared relationship is fine and the
      // only complaint is about the id the body used without declaring it.
      final problems = auditOpcPackage(bytes);
      expect(problems.map((problem) => problem.kind), <String>[
        'danglingReference',
      ]);
      expect(problems.single.detail, contains('rId7'));
    });

    test('a part that uses relationships with no .rels at all is reported', () {
      final bytes = package(
        document:
            '<w:document><w:body><w:r r:id="rId1"/></w:body></w:document>',
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('relationshipsAbsent'),
      );
    });

    test('a URI in a Target without TargetMode is reported', () {
      final bytes = package(
        document:
            '<w:document><w:body><w:hyperlink r:id="rId9"/></w:body></w:document>',
        documentRels:
            '<Relationships><Relationship Id="rId9" Type="http://a/hyperlink" '
            'Target="https://example.com"/></Relationships>',
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('externalWithoutTargetMode'),
      );
    });

    test('TargetMode="External" on a target that is a part is reported', () {
      // The inverse slip: the reader is told to go outside the package for something
      // that is sitting inside it. `Target` here is relative to `word/`, the folder of
      // the part the relationship belongs to, which is what makes it resolve to the
      // document part that is in the package.
      final bytes = package(
        document:
            '<w:document><w:body><w:hyperlink r:id="rId9"/></w:body></w:document>',
        documentRels:
            '<Relationships><Relationship Id="rId9" Type="http://a/hyperlink" '
            'Target="document.xml" TargetMode="External"/></Relationships>',
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('externalShadowsPart'),
      );
    });

    test('a relative external target is not a problem', () {
      // `[下一篇文章](next.docx)` is a thing an author writes, and pointing outside
      // the package at a sibling file is what TargetMode="External" means. An audit
      // that required a scheme here would fail the app's own export, which is how a
      // guard earns a ignore-everybody reputation.
      final bytes = package(
        document:
            '<w:document><w:body><w:hyperlink r:id="rId9"/></w:body></w:document>',
        documentRels:
            '<Relationships><Relationship Id="rId9" Type="http://a/hyperlink" '
            'Target="./next.docx" TargetMode="External"/></Relationships>',
      );

      expect(auditOpcPackage(bytes), isEmpty);
    });

    test(
      'a relationship written with its attributes in another order is still read',
      () {
        // Attribute order is not part of the format - another tool's writer may put
        // `TargetMode` first, as the packages this audit was checked against do in
        // other places. A parser that expects `Target` before `TargetMode` reads the
        // attribute as absent and reports a valid package as broken, which is worse
        // than the reverse: it gets the guard deleted.
        final bytes = package(
          document:
              '<w:document><w:body><w:hyperlink r:id="rId9"/></w:body></w:document>',
          documentRels:
              '<Relationships><Relationship TargetMode="External" '
              'Target="https://example.com" Type="http://a/hyperlink" Id="rId9"/>'
              '</Relationships>',
        );

        expect(auditOpcPackage(bytes), isEmpty);
      },
    );

    test('a package with no content types at all stops there', () {
      final bytes = package(dropContentTypes: true);

      expect(auditOpcPackage(bytes).single.kind, 'contentTypesAbsent');
    });
  });

  group('what the audit must not mistake for a problem', () {
    test('a target that walks up out of the part folder resolves', () {
      // Word itself writes this shape: `word/_rels/document.xml.rels` addressing
      // `../customXml/item1.xml`. A resolver that strips `..` from the target alone,
      // instead of popping the folder it is relative to, reports a real package as
      // corrupt - which is exactly how an over-strict guard gets deleted.
      final bytes = package(
        contentTypes:
            '<Types><Default Extension="rels" ContentType="text"/>'
            '<Default Extension="xml" ContentType="text"/>'
            '<Override PartName="/word/document.xml" ContentType="text"/>'
            '<Override PartName="/customXml/item1.xml" ContentType="text"/></Types>',
        document:
            '<w:document><w:body><w:customXml r:id="rId1"/></w:body></w:document>',
        documentRels:
            '<Relationships><Relationship Id="rId1" Type="http://a/customXml" '
            'Target="../customXml/item1.xml"/></Relationships>',
        extraParts: [ZipEntry.text('customXml/item1.xml', '<root/>')],
      );

      expect(auditOpcPackage(bytes), isEmpty);
    });

    test('a target that walks up out of the package does not resolve', () {
      final bytes = package(
        document:
            '<w:document><w:body><w:customXml r:id="rId1"/></w:body></w:document>',
        documentRels:
            '<Relationships><Relationship Id="rId1" Type="http://a/customXml" '
            'Target="../../outside.xml"/></Relationships>',
      );

      expect(
        auditOpcPackage(bytes).map((problem) => problem.kind),
        contains('unresolvableTarget'),
      );
    });

    test('an author writing about this format does not break the audit', () {
      // The trap that would make a shared audit useless: text nodes are not
      // quote-escaped, so an article whose body contains the literal
      // `r:id="rId9"` - a blog post about DOCX, a code block copied from a spec -
      // reads as a relationship reference unless references are taken from inside
      // tags only.
      final bytes = bytesFor([
        article(
          body: '''
Word 用关系来指向别的部件：

```xml
<w:hyperlink r:id="rId9">
<Relationship Id="rId9" Type="http://a" Target="../missing.xml"/>
```

行文中也一样提到 `r:id="rId9"` 与 `[Content_Types].xml`。
''',
        ),
      ]);

      expect(auditOpcPackage(bytes), isEmpty);
    });

    test(
      'a part whose name contains a dot in a directory is typed by extension',
      () {
        // `[Content_Types].xml` itself has a dot and brackets in its name, and
        // `word/_rels/document.xml.rels` has two: extension matching has to take the
        // text after the last dot, not the first.
        final bytes = package(
          document:
              '<w:document><w:body><w:customXml r:id="rId1"/></w:body></w:document>',
          documentRels:
              '<Relationships><Relationship Id="rId1" Type="http://a/styles" '
              'Target="styles.xml"/></Relationships>',
          extraParts: [ZipEntry.text('word/styles.xml', '<w:styles/>')],
        );

        expect(auditOpcPackage(bytes), isEmpty);
      },
    );
  });
}
