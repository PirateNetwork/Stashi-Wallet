import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/audit_runtime_translations.dart';

void main() {
  List<String> untranslated(String source) {
    final parsed = parseString(content: source);
    final visitor = TranslationAuditVisitor(
      'lib/example.dart',
      parsed.lineInfo,
    );
    parsed.unit.accept(visitor);
    return visitor.untranslatedUiCandidates;
  }

  test('comparison sentinels in UI conditions are not displayed text', () {
    expect(
      untranslated('''
      void example() {
        final subtitle = value == 'Unknown' ? 'Unknown'.tr : value;
      }
    '''),
      isEmpty,
    );
  });

  test('still reports untranslated conditional branches', () {
    final findings = untranslated('''
      void example() {
        Text(value == 'Unknown' ? 'Version unavailable' : 'Current version');
      }
    ''');
    expect(findings, hasLength(2));
    expect(findings.join('\n'), contains('Version unavailable'));
    expect(findings.join('\n'), contains('Current version'));
    expect(findings.join('\n'), isNot(contains('Unknown')));
  });

  test('does not exempt text outside a condition', () {
    expect(
      untranslated('''
      void example() { Text('Unknown'); }
    '''),
      hasLength(1),
    );
  });

  test('protocol keys and predicate values are not user-facing error text', () {
    expect(
      untranslated('''
      void example() {
        final error = response['error_type'];
        final reason = response['cancellation_reason'];
        final errors = events.any((name) => name.endsWith('Failed') || name == 'Aborted');
        Text(errors ? 'Recovery needed'.tr : 'Ready'.tr);
      }
    '''),
      isEmpty,
    );
  });

  test('predicate exemptions do not hide untranslated display branches', () {
    final findings = untranslated('''
      void example() {
        Text(name.endsWith('Failed') ? 'Recovery needed' : 'Ready');
      }
    ''');
    expect(findings, hasLength(2));
    expect(findings.join('\n'), isNot(contains('Failed')));
  });
}
