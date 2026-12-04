import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lexicard/main.dart';
import 'package:lexicard/translation_languages.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('parseTranslatorJson extracts and normalizes strict fields', () {
    final fields = TranslatorFields.fromJsonResponse('''
Here is JSON:
{"definition":"To test something.","importance":42,"translation":"проверять","formed_from":"From Latin testum.","sentence":"I test the app."}
''');

    expect(fields.definition, 'To test something.');
    expect(fields.importance, 10);
    expect(fields.translation, 'проверять');
    expect(fields.formedFrom, 'From Latin testum.');
    expect(fields.sentence, 'I test the app.');
  });

  test(
    'translation request uses the selected non-English language pair',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/v1/chat/completions');
        final body = jsonDecode(utf8.decode(request.bodyBytes)) as Map;
        expect(body['response_format'], {'type': 'json_object'});
        final messages = body['messages'] as List;
        final prompt = (messages.first as Map)['content'] as String;
        expect(prompt, contains('The source language is French.'));
        expect(prompt, contains('Translate the word into Japanese.'));
        expect(
          prompt,
          contains(
            'Write the definition, word origin, and example in the source language.',
          ),
        );
        expect(prompt, contains('Return ONLY a JSON object'));
        expect(
          RegExp(r'"([a-z_]+)":').allMatches(prompt).map((match) => match[1]),
          orderedEquals([
            'definition',
            'importance',
            'translation',
            'formed_from',
            'sentence',
          ]),
        );
        expect((messages.last as Map)['content'], contains('éclair'));
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'definition': 'Une lumière soudaine.',
                    'importance': 7,
                    'translation': '稲妻',
                    'formed_from': 'Du verbe éclairer.',
                    'sentence': 'Un éclair traverse le ciel.',
                  }),
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);

      final card = await OpenAiCompatibleTranslator(client: client).translate(
        'éclair',
        const TranslatorSettings(
          baseUrl: 'https://example.test/v1',
          apiKey: '',
          model: 'fake-model',
          sourceLanguage: 'French',
          targetLanguage: 'Japanese',
        ),
      );
      expect(card.translation, '稲妻');
      expect(card.definition, 'Une lumière soudaine.');
    },
  );

  test('automatic source detection can translate into English', () {
    final prompt = buildSystemPrompt(
      sourceLanguage: autoDetectLanguage,
      targetLanguage: 'English',
    );
    expect(prompt, contains('Detect the language of the input word'));
    expect(prompt, contains('Translate the word into English.'));
    expect(prompt, isNot(contains(autoDetectLanguage)));
  });

  test(
    'persisted language settings preserve existing target preferences',
    () async {
      SharedPreferences.setMockInitialValues({
        'lexicard.targetLanguage.v1': 'Spanish',
      });
      final store = PersistedAppSettingsStore();
      expect(await store.loadSourceLanguage(), isNull);
      expect(await store.loadTargetLanguage(), 'Spanish');

      await store.saveSourceLanguage(autoDetectLanguage);
      await store.saveTargetLanguage('English');
      final reloaded = PersistedAppSettingsStore();
      expect(await reloaded.loadSourceLanguage(), autoDetectLanguage);
      expect(await reloaded.loadTargetLanguage(), 'English');
    },
  );

  test('fresh settings do not install provider templates', () async {
    SharedPreferences.setMockInitialValues({});
    final store = PersistedAppSettingsStore();
    expect(await store.loadProviders(), isEmpty);
    expect(await store.loadSelectedProviderId(), isNull);
  });

  test('saved providers and keys survive reload until removed', () async {
    final prefs = <String, Object>{
      'lexicard.providers.v1':
          '[{"id":"openrouter","name":"OpenRouter","baseUrl":"https://openrouter.ai/api/v1","model":"saved-model"}]',
      'lexicard.selectedProviderId.v1': 'openrouter',
    };
    SharedPreferences.setMockInitialValues(prefs);
    FlutterSecureStorage.setMockInitialValues({
      'lexicard.providerApiKey.openrouter': 'saved-key',
    });
    addTearDown(() => FlutterSecureStorage.setMockInitialValues({}));
    final store = PersistedAppSettingsStore();
    final profile = (await store.loadProviders()).single;
    expect(profile.model, 'saved-model');
    expect(profile.apiKey, 'saved-key');
    expect(await store.loadSelectedProviderId(), profile.id);

    await store.saveProviders([]);
    await store.saveSelectedProviderId(null);
    final reloaded = PersistedAppSettingsStore();
    expect(await reloaded.loadProviders(), isEmpty);
    expect(await reloaded.loadSelectedProviderId(), isNull);
    expect(
      await const FlutterSecureStorage().read(
        key: 'lexicard.providerApiKey.openrouter',
      ),
      isNull,
    );
  });

  test('copied card labels match the language pair', () {
    final fields = TranslatorFields(
      definition: 'A useful word.',
      importance: 8,
      translation: 'полезный',
      formedFrom: 'From use + -ful.',
      sentence: 'This is a useful app.',
    );

    final text = fields.toDisplayText(
      sourceLanguage: 'English',
      targetLanguage: 'Russian',
    );

    expect(text, contains('Definition (English):'));
    expect(text, contains('Importance (1–10):\n8\n\n'));
    expect(text, contains('Translation (Russian):'));
    expect(text, contains('Formed from:'));
    expect(text, contains('Simple sentence:'));
    expect(
      fields.toDisplayText(
        sourceLanguage: autoDetectLanguage,
        targetLanguage: 'Russian',
      ),
      startsWith('Definition:\n'),
    );
  });
}
