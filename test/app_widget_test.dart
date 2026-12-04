import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lexicard/main.dart';

class FakeTranslator implements WordTranslator {
  FakeTranslator({
    this.fields = const TranslatorFields(
      definition: 'A pleasant surprise.',
      importance: 7,
      translation: 'приятная неожиданность',
      formedFrom: 'From Latin serenus + dipity-like formation.',
      sentence: 'Serendipity helped her find the book.',
    ),
  });

  final TranslatorFields fields;
  TranslatorSettings? lastSettings;

  @override
  Future<TranslatorFields> translate(
    String word,
    TranslatorSettings settings,
  ) async {
    lastSettings = settings;
    return fields;
  }

  @override
  Future<String> testConnection(TranslatorSettings settings) async {
    lastSettings = settings;
    return 'ok';
  }
}

Future<void> _pumpApp(
  WidgetTester tester,
  FakeTranslator translator, {
  AppSettingsStore? settingsStore,
}) async {
  await tester.pumpWidget(
    LexiCardApp(
      translator: translator,
      settingsStore: settingsStore ?? InMemoryAppSettingsStore(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'MVP translates a word into strict fields without Anki or Obsidian UI',
    (tester) async {
      await _pumpApp(tester, FakeTranslator());

      expect(find.textContaining('Anki'), findsNothing);
      expect(find.textContaining('Obsidian'), findsNothing);

      await tester.enterText(
        find.byKey(const Key('word-input')),
        'serendipity',
      );
      await tester.ensureVisible(find.byKey(const Key('translate-button')));
      await tester.ensureVisible(find.byKey(const Key('translate-button')));
      await tester.tap(find.byKey(const Key('translate-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('definition-block')), findsOneWidget);
      expect(find.byKey(const Key('copy-definition-button')), findsOneWidget);
      expect(find.text('AI vocabulary card generator'), findsNothing);
      expect(find.byKey(const Key('version-feature-label')), findsNothing);
      expect(find.byKey(const Key('settings-button')), findsOneWidget);
      expect(find.byKey(const Key('open-settings-page-button')), findsNothing);
      expect(find.byKey(const Key('main-ai-settings-button')), findsNothing);
      expect(find.text('Result'), findsOneWidget);
      expect(find.text('Definition'), findsOneWidget);
      expect(find.text('Importance'), findsOneWidget);
      expect(find.text('7 / 10'), findsOneWidget);
      expect(find.text('Origin'), findsOneWidget);
      expect(find.text('Example'), findsOneWidget);
      expect(find.textContaining('приятная неожиданность'), findsOneWidget);
    },
  );

  testWidgets('settings page selects built-in OpenAI-compatible providers', (
    tester,
  ) async {
    final fake = FakeTranslator();
    await _pumpApp(tester, fake);

    expect(find.text('OpenRouter'), findsOneWidget);
    expect(find.text('Ollama'), findsNothing);

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Ollama'), findsOneWidget);

    await tester.drag(find.byType(ListView), const Offset(0, -260));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('use-provider-ollama-cloud')));
    await tester.tap(find.byKey(const Key('save-settings-button')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('word-input')), 'approach');
    await tester.ensureVisible(find.byKey(const Key('translate-button')));
    await tester.tap(find.byKey(const Key('translate-button')));
    await tester.pumpAndSettle();

    expect(fake.lastSettings!.baseUrl, 'https://ollama.com/v1');
    expect(fake.lastSettings!.model, 'qwen3:4b');
  });

  testWidgets('custom provider and API key are saved then used', (
    tester,
  ) async {
    final fake = FakeTranslator();
    final store = InMemoryAppSettingsStore();
    await _pumpApp(tester, fake, settingsStore: store);

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-provider-button')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('provider-name-input')),
      'DeepInfra',
    );
    await tester.enterText(
      find.byKey(const Key('provider-base-url-input')),
      'https://api.deepinfra.com/v1/openai/',
    );
    await tester.enterText(
      find.byKey(const Key('provider-model-input')),
      'meta-llama/Llama-3.3-70B-Instruct',
    );
    await tester.enterText(
      find.byKey(const Key('provider-api-key-input')),
      'secret-token',
    );
    await tester.tap(find.byKey(const Key('save-provider-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-settings-button')));
    await tester.pumpAndSettle();

    expect(find.text('DeepInfra'), findsOneWidget);
    expect(find.text('meta-llama/Llama-3.3-70B-Instruct'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('word-input')), 'approach');
    await tester.ensureVisible(find.byKey(const Key('translate-button')));
    await tester.tap(find.byKey(const Key('translate-button')));
    await tester.pumpAndSettle();

    expect(fake.lastSettings!.baseUrl, 'https://api.deepinfra.com/v1/openai');
    expect(fake.lastSettings!.model, 'meta-llama/Llama-3.3-70B-Instruct');
    expect(fake.lastSettings!.apiKey, 'secret-token');

    final savedProviders = await store.loadProviders();
    expect(
      savedProviders.singleWhere((item) => item.name == 'DeepInfra').apiKey,
      'secret-token',
    );
  });

  testWidgets('Test API button reports connection status', (tester) async {
    await _pumpApp(tester, FakeTranslator());

    expect(find.byKey(const Key('test-api-button')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('test-api-button')));
    await tester.tap(find.byKey(const Key('test-api-button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('API OK'), findsOneWidget);
  });

  testWidgets('provider model is edited in settings', (tester) async {
    final fake = FakeTranslator();
    await _pumpApp(tester, fake);

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-provider-openrouter')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('provider-model-input')), findsOneWidget);
    expect(find.byKey(const Key('model-dropdown')), findsNothing);

    await tester.enterText(
      find.byKey(const Key('provider-model-input')),
      'deepseek-v4-flash',
    );
    await tester.tap(find.byKey(const Key('save-provider-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-settings-button')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('word-input')), 'approach');
    await tester.ensureVisible(find.byKey(const Key('translate-button')));
    await tester.tap(find.byKey(const Key('translate-button')));
    await tester.pumpAndSettle();

    expect(fake.lastSettings!.model, 'deepseek-v4-flash');
  });

  testWidgets(
    'provider model and API key persist immediately without page save',
    (tester) async {
      final fake = FakeTranslator();
      final store = InMemoryAppSettingsStore();
      await _pumpApp(tester, fake, settingsStore: store);

      await tester.tap(find.byKey(const Key('settings-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-provider-openrouter')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('provider-model-input')),
        'persisted-model',
      );
      await tester.enterText(
        find.byKey(const Key('provider-api-key-input')),
        'persisted-key',
      );
      await tester.tap(find.byKey(const Key('save-provider-button')));
      await tester.pumpAndSettle();

      final savedProvider = (await store.loadProviders()).singleWhere(
        (provider) => provider.id == 'openrouter',
      );
      expect(savedProvider.model, 'persisted-model');
      expect(savedProvider.apiKey, 'persisted-key');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('persisted-model'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _pumpApp(tester, fake, settingsStore: store);

      expect(find.text('persisted-model'), findsOneWidget);
    },
  );

  testWidgets(
    'editing a model keeps the saved API key when key field is blank',
    (tester) async {
      final fake = FakeTranslator();
      final store = InMemoryAppSettingsStore(
        providers: const [
          AiProviderProfile(
            id: 'custom-1',
            name: 'Custom',
            baseUrl: 'https://api.example.com/v1',
            model: 'old-model',
            apiKey: 'saved-key',
          ),
        ],
        selectedProviderId: 'custom-1',
      );
      await _pumpApp(tester, fake, settingsStore: store);

      await tester.tap(find.byKey(const Key('settings-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-provider-custom-1')));
      await tester.pumpAndSettle();

      expect(find.text('Leave blank to keep saved key'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('provider-model-input')),
        'new-model',
      );
      await tester.tap(find.byKey(const Key('save-provider-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-settings-button')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('word-input')), 'approach');
      await tester.ensureVisible(find.byKey(const Key('translate-button')));
      await tester.tap(find.byKey(const Key('translate-button')));
      await tester.pumpAndSettle();

      expect(fake.lastSettings!.model, 'new-model');
      expect(fake.lastSettings!.apiKey, 'saved-key');
    },
  );

  testWidgets(
    'searchable language pickers autosave and use a non-English pair',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fake = FakeTranslator(
        fields: const TranslatorFields(
          definition: 'Частина доби після ночі.',
          importance: 9,
          translation: 'सुबह',
          formedFrom: 'Споріднене зі словом «рано».',
          sentence: 'Ранок був сонячний.',
        ),
      );
      final store = InMemoryAppSettingsStore();
      await _pumpApp(tester, fake, settingsStore: store);
      expect(find.text('English → Russian'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings-button')));
      await tester.pumpAndSettle();
      expect(find.text('Providers'), findsOneWidget);
      expect(find.text('Translate from'), findsOneWidget);
      expect(find.text('Translate to'), findsOneWidget);

      final search = find.byKey(const Key('language-search'));
      await tester.tap(
        find.byKey(const Key('settings-source-language-selector')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Auto-detect'), findsOneWidget);
      await tester.enterText(search, 'no_such_language');
      await tester.pumpAndSettle();
      expect(find.text('No matches. Try another language.'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Auto-detect'), findsOneWidget);
      await tester.enterText(search, 'UKRA');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Ukrainian'));
      await tester.pumpAndSettle();
      expect(await store.loadSourceLanguage(), 'Ukrainian');

      await tester.tap(
        find.byKey(const Key('settings-target-language-selector')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(search, 'auto-detect');
      await tester.pumpAndSettle();
      expect(find.text('Auto-detect'), findsNothing);
      await tester.enterText(search, 'Hindi');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Hindi'));
      await tester.pumpAndSettle();
      expect(await store.loadTargetLanguage(), 'Hindi');

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Ukrainian → Hindi'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpApp(tester, fake, settingsStore: store);
      expect(find.text('Ukrainian → Hindi'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('word-input')), 'ранок');
      await tester.ensureVisible(find.byKey(const Key('translate-button')));
      await tester.tap(find.byKey(const Key('translate-button')));
      await tester.pumpAndSettle();
      expect(fake.lastSettings!.sourceLanguage, 'Ukrainian');
      expect(fake.lastSettings!.targetLanguage, 'Hindi');
      expect(find.text('सुबह'), findsOneWidget);
    },
  );

  testWidgets('source can be set to Auto-detect with an existing target', (
    tester,
  ) async {
    final fake = FakeTranslator();
    final store = InMemoryAppSettingsStore(targetLanguage: 'Japanese');
    await _pumpApp(tester, fake, settingsStore: store);
    expect(find.text('English → Japanese'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('settings-source-language-selector')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auto-detect'));
    await tester.pumpAndSettle();
    expect(await store.loadSourceLanguage(), 'Auto-detect');
    await tester.tap(find.byKey(const Key('save-settings-button')));
    await tester.pumpAndSettle();
    expect(find.text('Auto-detect → Japanese'), findsOneWidget);
  });

  testWidgets('language search works in landscape with larger text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(667, 375));
    final dispatcher = tester.platformDispatcher;
    dispatcher.textScaleFactorTestValue = 2;
    dispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(() async {
      dispatcher.clearTextScaleFactorTestValue();
      dispatcher.clearAccessibilityFeaturesTestValue();
      await tester.binding.setSurfaceSize(null);
    });
    await _pumpApp(tester, FakeTranslator());

    await tester.tap(find.byKey(const Key('settings-button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('settings-target-language-selector')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('language-search')), 'vietnam');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Vietnamese'));
    await tester.pumpAndSettle();
    expect(find.text('Vietnamese'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('definition block can be copied to clipboard', (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          final data = Map<String, dynamic>.from(call.arguments as Map);
          copiedText = data['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pumpApp(
      tester,
      FakeTranslator(
        fields: const TranslatorFields(
          definition: 'Une lumière soudaine.',
          importance: 7,
          translation: 'relámpago',
          formedFrom: 'Du verbe éclairer.',
          sentence: 'Un éclair traverse le ciel.',
        ),
      ),
      settingsStore: InMemoryAppSettingsStore(
        sourceLanguage: 'French',
        targetLanguage: 'Spanish',
      ),
    );
    await tester.enterText(find.byKey(const Key('word-input')), 'éclair');
    await tester.ensureVisible(find.byKey(const Key('translate-button')));
    await tester.ensureVisible(find.byKey(const Key('translate-button')));
    await tester.tap(find.byKey(const Key('translate-button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('copy-definition-button')));
    await tester.tap(find.byKey(const Key('copy-definition-button')));
    await tester.pump();

    expect(copiedText, contains('Definition (French):'));
    expect(copiedText, contains('Une lumière soudaine.'));
    expect(copiedText, contains('Importance (1–10):\n7\n\n'));
    expect(copiedText, contains('Translation (Spanish):\nrelámpago'));
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('app uses a readable high-contrast dark theme', (tester) async {
    await _pumpApp(tester, FakeTranslator());

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final theme = materialApp.theme!;

    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, Colors.black);
    expect(theme.colorScheme.primary, Colors.white);
    expect(theme.colorScheme.surface, const Color(0xFF111111));
    expect(theme.colorScheme.onSurface, Colors.white);
    expect(theme.cardTheme.color, const Color(0xFF111111));
    expect(theme.inputDecorationTheme.filled, isTrue);
    expect(theme.inputDecorationTheme.fillColor, const Color(0xFF111111));
    expect(theme.appBarTheme.backgroundColor, Colors.black);
    expect(theme.appBarTheme.foregroundColor, Colors.white);
    expect(
      theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
      Colors.white,
    );
    expect(
      theme.filledButtonTheme.style!.foregroundColor!.resolve({}),
      Colors.black,
    );
  });
}
