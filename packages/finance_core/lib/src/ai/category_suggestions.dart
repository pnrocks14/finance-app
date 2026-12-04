import '../models/enums.dart';

/// A payee whose transactions still need a category, as the AI sees it.
final class PayeeToSort {
  const PayeeToSort({
    required this.key,
    required this.name,
    required this.direction,
    required this.transactionIds,
  });

  /// Groups the payee's transactions; never sent.
  final String key;

  /// Shown to you; sent only after [redactPayee].
  final String name;
  final Direction direction;
  final List<String> transactionIds;
}

final class CategoryChoice {
  const CategoryChoice(this.id, this.name);

  final String id;
  final String name;
}

/// One suggestion, checked against the payees and categories that were sent.
final class CategorySuggestion {
  const CategorySuggestion({
    required this.payee,
    required this.categoryId,
    required this.reason,
  });

  final PayeeToSort payee;
  final String categoryId;
  final String reason;
}

/// What leaves the phone for category suggestions, by field name. Shown on
/// the consent sheet and stored with each request.
const categoryAskFields = [
  'payee.name (long numbers hidden)',
  'payee.money_in_or_out',
  'category.name',
];

/// Hides anything that could be a phone, account or card number: every run
/// of 4 or more digits becomes `####`.
String redactPayee(String name) =>
    name.replaceAll(RegExp(r'\d{4,}'), '####').trim();

final class CategoryAsk {
  const CategoryAsk(this.system, this.prompt, this.schema);

  final String system;
  final String prompt;
  final Map<String, Object?> schema;
}

/// The question for suggesting categories. Payees are numbered, not keyed,
/// and only redacted names and in/out are sent: no amounts, dates,
/// accounts, notes or message text.
CategoryAsk buildCategoryAsk(
  List<PayeeToSort> payees,
  List<CategoryChoice> categories,
) {
  final lines = [
    for (var i = 0; i < payees.length; i++)
      'p${i + 1}: ${redactPayee(payees[i].name)} '
          '(${payees[i].direction == Direction.debit ? 'money out' : 'money in'})',
  ];
  return CategoryAsk(
    'You help sort personal bank transactions in India into spending '
        'categories. For each payee pick the single best category from the '
        'list, using only its id. Skip a payee when you are not reasonably '
        'sure; a wrong category is worse than none. Give a short reason '
        '(under 15 words) a person can check.',
    'Categories:\n'
        '${[for (final c in categories) '${c.id}: ${c.name}'].join('\n')}\n\n'
        'Payees:\n${lines.join('\n')}',
    {
      'type': 'object',
      'properties': {
        'suggestions': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'payee': {'type': 'string'},
              'category_id': {'type': 'string'},
              'reason': {'type': 'string'},
            },
            'required': ['payee', 'category_id', 'reason'],
            'additionalProperties': false,
          },
        },
      },
      'required': ['suggestions'],
      'additionalProperties': false,
    },
  );
}

/// Reads the answer. Anything naming a payee or category that wasn't sent
/// is dropped, as is a second suggestion for the same payee.
List<CategorySuggestion> readCategorySuggestions(
  Map<String, Object?> json,
  List<PayeeToSort> payees,
  List<CategoryChoice> categories,
) {
  final ids = {for (final c in categories) c.id};
  final seen = <int>{};
  final out = <CategorySuggestion>[];
  for (final item in (json['suggestions'] as List? ?? const [])) {
    if (item is! Map) continue;
    final ref = item['payee'];
    final category = item['category_id'];
    final reason = item['reason'];
    if (ref is! String || category is! String || !ids.contains(category)) {
      continue;
    }
    final n = int.tryParse(ref.replaceFirst(RegExp('^p'), ''));
    if (n == null || n < 1 || n > payees.length || !seen.add(n)) continue;
    out.add(
      CategorySuggestion(
        payee: payees[n - 1],
        categoryId: category,
        reason: reason is String ? reason.trim() : '',
      ),
    );
  }
  return out;
}
