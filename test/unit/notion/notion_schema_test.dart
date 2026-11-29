import 'package:belog/features/blog/domain/notion/notion_schema.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reading a Notion database's schema and choosing a mapping.
///
/// The rule under test: the app never assumes a property name, and a mapping
/// that no longer fits the schema is re-resolved rather than written to the
/// wrong field.
void main() {
  const schema = NotionDatabaseSchema(
    dataSourceId: 'ds-1',
    title: 'Articles',
    properties: [
      NotionProperty(
        name: 'Name',
        id: 'title',
        type: NotionPropertyType.title,
      ),
      NotionProperty(
        name: 'Summary',
        id: 'p2',
        type: NotionPropertyType.richText,
      ),
      NotionProperty(
        name: 'Tags',
        id: 'p3',
        type: NotionPropertyType.multiSelect,
        options: ['draft', 'notes'],
      ),
      NotionProperty(
        name: 'Status',
        id: 'p4',
        type: NotionPropertyType.status,
        options: ['Draft', 'Published'],
      ),
      NotionProperty(
        name: 'Words',
        id: 'p5',
        type: NotionPropertyType.number,
      ),
      NotionProperty(
        name: 'Formula',
        id: 'p6',
        type: NotionPropertyType.formula,
        readOnlyReason: 'computed by Notion',
      ),
    ],
  );

  test('the title property is found by type, not by name', () {
    expect(schema.titleProperty?.name, 'Name');
  });

  test('a suggestion maps only the fields whose types fit', () {
    final mapping = NotionFieldMapping.suggest(schema);
    expect(mapping.titleProperty, 'Name');
    expect(mapping.summaryProperty, 'Summary');
    expect(mapping.tagsProperty, 'Tags');
    // "Status" is not silently taken for the draft flag: the option that means
    // draft would be a guess.
    expect(mapping.isUsable, isTrue);
  });

  test('read-only properties are not offered as writable', () {
    final formula = schema.property('Formula')!;
    expect(formula.isWritable, isFalse);
  });

  test('a number property does not hold text', () {
    for (final type in NotionPropertyType.values) {
      final holds = type.holdsText;
      switch (type) {
        case NotionPropertyType.formula:
        case NotionPropertyType.relation:
        case NotionPropertyType.rollup:
        case NotionPropertyType.people:
        case NotionPropertyType.files:
        case NotionPropertyType.createdTime:
        case NotionPropertyType.lastEditedTime:
        case NotionPropertyType.createdBy:
        case NotionPropertyType.lastEditedBy:
        case NotionPropertyType.uniqueId:
        case NotionPropertyType.verification:
        case NotionPropertyType.place:
        case NotionPropertyType.button:
        case NotionPropertyType.unsupported:
          expect(holds, isFalse, reason: '$type must not hold text');
        default:
          expect(holds, isTrue, reason: '$type should hold text');
      }
    }
  });

  test('remap keeps a role when the property still exists with its type', () {
    const mapping = NotionFieldMapping(
      dataSourceId: 'ds-1',
      titleProperty: 'Name',
      summaryProperty: 'Summary',
      tagsProperty: 'Tags',
    );
    final remapped = mapping.remap(schema);
    expect(remapped.titleProperty, 'Name');
    expect(remapped.summaryProperty, 'Summary');
    expect(remapped.tagsProperty, 'Tags');
  });

  test('remap drops a role whose property changed type', () {
    const mapping = NotionFieldMapping(
      dataSourceId: 'ds-1',
      titleProperty: 'Name',
      summaryProperty: 'Words',
    );
    final remapped = mapping.remap(schema);
    expect(remapped.summaryProperty, isNull);
  });

  test('remap falls back to the title property when the old one vanished', () {
    const mapping = NotionFieldMapping(
      dataSourceId: 'ds-1',
      titleProperty: 'Old title',
    );
    final remapped = mapping.remap(schema);
    expect(remapped.titleProperty, 'Name');
  });

  test('the signature changes when a property is renamed or retyped', () {
    final renamed = NotionDatabaseSchema(
      dataSourceId: 'ds-1',
      title: 'Articles',
      properties: [
        for (final property in schema.properties)
          if (property.name == 'Summary')
            NotionProperty(
              name: 'Blurb',
              id: property.id,
              type: property.type,
            )
          else
            property,
      ],
    );
    expect(renamed.signature, isNot(schema.signature));
  });

  test('the mapping survives a JSON round trip', () {
    const mapping = NotionFieldMapping(
      dataSourceId: 'ds-1',
      titleProperty: 'Name',
      tagsProperty: 'Tags',
      draftProperty: 'Status',
    );
    final restored = NotionFieldMapping.fromJson('ds-1', mapping.toJson());
    expect(restored.titleProperty, 'Name');
    expect(restored.tagsProperty, 'Tags');
    expect(restored.draftProperty, 'Status');
  });
}
