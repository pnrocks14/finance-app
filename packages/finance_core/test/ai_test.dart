import 'dart:convert';

import 'package:finance_core/finance_core.dart';
import 'package:test/test.dart';

const _schema = <String, Object?>{'type': 'object'};

String _ok(Object json) => jsonEncode({
  'model': 'claude-opus-5-5',
  'stop_reason': 'end_turn',
  'content': [
    {'type': 'text', 'text': jsonEncode(json)},
  ],
  'usage': {'input_tokens': 120, 'output_tokens': 30},
});

void main() {
  group('AnthropicProvider', () {
    test('sends the key as a header and nothing but the question', () async {
      AiHttpRequest? seen;
      final p = AnthropicProvider((r) async {
        seen = r;
        return AiHttpResponse(200, _ok({'a': 1}));
      });
      final reply = await p.askJson(
        apiKey: 'key-1',
        system: 'sys',
        prompt: 'hello',
        schema: _schema,
      );
      expect(reply.json, {'a': 1});
      expect(reply.tokens, 150);
      expect(seen!.headers['x-api-key'], 'key-1');
      expect(seen!.headers['anthropic-version'], '2026-10-21');
      expect(seen!.body, isNot(contains('key-1')));
      final body = jsonDecode(seen!.body) as Map<String, Object?>;
      expect(body['model'], 'claude-opus-5-5');
      expect(body.containsKey('thinking'), isFalse);
    });

    test('maps failures', () async {
      Future<AiFailure> failure(int status, [String body = '{}']) async {
        final p = AnthropicProvider((_) async => AiHttpResponse(status, body));
        try {
          await p.askJson(apiKey: 'k', system: '', prompt: '', schema: _schema);
        } on AiException catch (e) {
          return e.failure;
        }
        fail('should have thrown');
      }

      expect(await failure(401), AiFailure.badKey);
      expect(await failure(429), AiFailure.rateLimited);
      expect(await failure(529), AiFailure.unavailable);
      expect(await failure(200, 'not json'), AiFailure.badReply);
      expect(
        await failure(200, jsonEncode({'stop_reason': 'refusal'})),
        AiFailure.refused,
      );
      expect(
        await failure(200, jsonEncode({'stop_reason': 'max_tokens'})),
        AiFailure.badReply,
      );
    });
  });

  group('askWithKeys', () {
    test('falls back to the backup key, but not for a refusal', () async {
      final tried = <String>[];
      final p = AnthropicProvider((r) async {
        tried.add(r.headers['x-api-key']!);
        return r.headers['x-api-key'] == 'bad'
            ? const AiHttpResponse(401, '{}')
            : AiHttpResponse(200, _ok({'ok': true}));
      });
      final r = await askWithKeys(
        p,
        keys: ['bad', ' good ', ''],
        system: '',
        prompt: '',
        schema: _schema,
      );
      expect(r.json, {'ok': true});
      expect(tried, ['bad', 'good']);

      final refusing = AnthropicProvider(
        (_) async =>
            AiHttpResponse(200, jsonEncode({'stop_reason': 'refusal'})),
      );
      await expectLater(
        askWithKeys(
          refusing,
          keys: ['a', 'b'],
          system: '',
          prompt: '',
          schema: _schema,
        ),
        throwsA(
          isA<AiException>().having((e) => e.failure, 'f', AiFailure.refused),
        ),
      );
      await expectLater(
        askWithKeys(
          p,
          keys: ['', ' '],
          system: '',
          prompt: '',
          schema: _schema,
        ),
        throwsA(
          isA<AiException>().having((e) => e.failure, 'f', AiFailure.noKey),
        ),
      );
    });
  });

  group('category suggestions', () {
    final payees = [
      const PayeeToSort(
        key: 'a',
        name: 'Swiggy 9876543210',
        direction: Direction.debit,
        transactionIds: ['t1'],
      ),
      const PayeeToSort(
        key: 'b',
        name: 'Acme Pay',
        direction: Direction.credit,
        transactionIds: ['t2'],
      ),
    ];
    const cats = [CategoryChoice('c1', 'Food'), CategoryChoice('c2', 'Pay')];

    test('sends only redacted names, direction and category names', () {
      final ask = buildCategoryAsk(payees, cats);
      expect(ask.prompt, contains('p1: Swiggy #### (money out)'));
      expect(ask.prompt, contains('p2: Acme Pay (money in)'));
      expect(ask.prompt, isNot(contains('9876543210')));
      expect(ask.prompt, isNot(contains('t1')));
    });

    test('drops answers about things that were not sent', () {
      final out = readCategorySuggestions(
        {
          'suggestions': [
            {'payee': 'p1', 'category_id': 'c1', 'reason': 'Food delivery'},
            {'payee': 'p1', 'category_id': 'c2', 'reason': 'twice'},
            {'payee': 'p9', 'category_id': 'c1', 'reason': 'no such payee'},
            {'payee': 'p2', 'category_id': 'zzz', 'reason': 'no such category'},
            {'payee': 'p2', 'category_id': 'c2', 'reason': 'Salary'},
          ],
        },
        payees,
        cats,
      );
      expect(out.map((s) => (s.payee.key, s.categoryId)), [
        ('a', 'c1'),
        ('b', 'c2'),
      ]);
    });
  });

  test('audit hashes depend on the entry before', () {
    String h(String prev) => auditHash(
      sequence: 2,
      event: 'proposal_applied',
      actor: 'user',
      proposalId: 'p',
      diff: null,
      prevHash: prev,
      at: DateTime.utc(2026, 12, 4),
    );
    expect(h('a'), isNot(h('b')));
    expect(h('a'), h('a'));
  });
}
