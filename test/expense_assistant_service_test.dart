import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:wallet/services/database_helper.dart';
import 'package:wallet/services/expense_assistant_service.dart';

void main() {
  setUp(() {
    dotenv.testLoad(fileInput: 'ZHIPU_API_KEY=test-key');
  });

  test('answers greetings locally without requesting an expense query plan',
      () async {
    final client = _QueuedClient([]);
    final service = ExpenseAssistantService(
      databaseHelper: _FakeDatabaseHelper(),
      httpClient: client,
    );

    final answer = await service.ask('Hello!');

    expect(answer, contains('questions about your expenses'));
    expect(client.models, isEmpty);
  });

  test('answers non-expense questions without parsing an expense date range',
      () async {
    final client = _QueuedClient([
      http.Response(
        _candidateResponse(
          '{"intent":"general","reply":"Photosynthesis is how plants make '
          'food from sunlight.","startDate":"","endDateExclusive":"",'
          '"tag":"","keyword":"","metric":"","groupBy":""}',
        ),
        200,
      ),
    ]);
    final service = ExpenseAssistantService(
      databaseHelper: _FakeDatabaseHelper(),
      httpClient: client,
    );

    final answer = await service.ask('What is photosynthesis?');

    expect(answer, contains('plants make food'));
    expect(client.models, ['glm-4.7-flash']);
    expect(client.apiKeys, ['Bearer test-key']);
    expect(
      client.requestBodies.first['response_format'],
      {'type': 'json_object'},
    );
  });

  test('retries a transient Zhipu error before returning the answer', () async {
    final client = _QueuedClient([
      http.Response('{"error":{"message":"High demand"}}', 503),
      http.Response(_candidateResponse('''
{"intent":"expense","reply":"","startDate":"2026-11-01",
"endDateExclusive":"2026-12-01","tag":"","keyword":"",
"metric":"total","groupBy":"none"}
'''), 200),
      http.Response(_candidateResponse('You spent 42 rupees.'), 200),
    ]);
    final service = ExpenseAssistantService(
      databaseHelper: _FakeDatabaseHelper(),
      httpClient: client,
    );

    final answer = await service.ask('How much did I spend this month?');

    expect(answer, 'You spent 42 rupees.');
    expect(
      client.models,
      [
        'glm-4.7-flash',
        'glm-4.7-flash',
        'glm-4.7-flash',
      ],
    );
    expect(client.apiKeys, everyElement('Bearer test-key'));
    expect(
        client.urls,
        everyElement(
          Uri.parse('https://open.bigmodel.cn/api/paas/v4/chat/completions'),
        ));
  });

  test('explains Zhipu model overload instead of showing a generic 429',
      () async {
    final client = _QueuedClient([
      http.Response(
        '{"error":{"code":"1305","message":"Model traffic is high"}}',
        429,
      ),
      http.Response(
        '{"error":{"code":"1305","message":"Model traffic is high"}}',
        429,
      ),
      http.Response(
        '{"error":{"code":"1305","message":"Model traffic is high"}}',
        429,
      ),
    ]);
    final service = ExpenseAssistantService(
      databaseHelper: _FakeDatabaseHelper(),
      httpClient: client,
    );

    await expectLater(
      service.ask('How much did I spend this month?'),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('high demand'),
        ),
      ),
    );
  });
}

String _candidateResponse(String text) => jsonEncode({
      'choices': [
        {
          'message': {'content': text},
        },
      ],
    });

class _QueuedClient extends http.BaseClient {
  _QueuedClient(this._responses);

  final List<http.Response> _responses;
  final models = <String>[];
  final apiKeys = <String?>[];
  final urls = <Uri>[];
  final requestBodies = <Map<String, dynamic>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body =
        jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    models.add(body['model'] as String);
    apiKeys.add(request.headers['authorization']);
    urls.add(request.url);
    requestBodies.add(body);
    final response = _responses.removeAt(0);
    return http.StreamedResponse(
      Stream.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
    );
  }
}

class _FakeDatabaseHelper implements DatabaseHelper {
  @override
  Future<Map<String, Object?>> summarizeExpenses({
    required DateTime startInclusive,
    required DateTime endExclusive,
    String? tag,
    String? keyword,
    required String groupBy,
  }) async =>
      {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
