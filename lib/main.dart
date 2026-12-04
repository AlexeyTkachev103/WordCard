import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'translation_languages.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(LexiCardApp(translator: OpenAiCompatibleTranslator()));
}

String buildSystemPrompt({
  required String sourceLanguage,
  required String targetLanguage,
}) {
  final sourceInstruction = sourceLanguage == autoDetectLanguage
      ? 'Detect the language of the input word and use it as the source language.'
      : 'The source language is $sourceLanguage.';
  return 'You create vocabulary cards from input words. '
      '$sourceInstruction Translate the word into $targetLanguage. '
      'Write the definition, word origin, and example in the source language. '
      'If the source and target languages match, give a short synonym or paraphrase '
      'as the translation. Return ONLY a JSON object with these five keys, no markdown: '
      '{"definition": string, "importance": int 1-10 '
      '(1-3 rare, 4-5 mid, 6-7 common, 8-10 very common in the source language), '
      '"translation": string ($targetLanguage, senses joined by "; "), '
      '"formed_from": string (short etymology or morphology; if unsure, '
      'say the origin is uncertain), '
      '"sentence": string (one simple sentence using the word)}. '
      'Keep every value on a single line and be concise.';
}

class TranslatorFields {
  const TranslatorFields({
    required this.definition,
    required this.importance,
    required this.translation,
    required this.formedFrom,
    required this.sentence,
  });

  final String definition;
  final int importance;
  final String translation;
  final String formedFrom;
  final String sentence;

  factory TranslatorFields.fromJsonResponse(String content) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('empty AI response');
    }

    var text = trimmed;
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fence != null) {
      text = fence.group(1)!.trim();
    }
    final object = RegExp(r'\{[\s\S]*\}').firstMatch(text);
    if (object != null) {
      text = object.group(0)!;
    }

    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('AI response is not a JSON object');
    }
    const required = [
      'definition',
      'importance',
      'translation',
      'formed_from',
      'sentence',
    ];
    for (final key in required) {
      if (!decoded.containsKey(key)) {
        throw FormatException('missing field: $key');
      }
    }

    final rawImportance = decoded['importance'];
    final parsedImportance = rawImportance is num
        ? rawImportance.toInt()
        : int.tryParse(rawImportance.toString()) ?? 5;

    return TranslatorFields(
      definition: decoded['definition'].toString().trim(),
      importance: parsedImportance.clamp(1, 10),
      translation: decoded['translation'].toString().trim(),
      formedFrom: decoded['formed_from'].toString().trim(),
      sentence: decoded['sentence'].toString().trim(),
    );
  }

  String toDisplayText({
    required String sourceLanguage,
    required String targetLanguage,
  }) {
    final sourceLabel = sourceLanguage == autoDetectLanguage
        ? 'Definition'
        : 'Definition ($sourceLanguage)';
    return '$sourceLabel:\n$definition\n\n'
        'Importance (1–10):\n$importance\n\n'
        'Translation ($targetLanguage):\n$translation\n\n'
        'Formed from:\n$formedFrom\n\n'
        'Simple sentence:\n$sentence';
  }
}

class TranslatorSettings {
  const TranslatorSettings({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required this.sourceLanguage,
    required this.targetLanguage,
    this.temperature = 0.3,
  });

  final String baseUrl;
  final String apiKey;
  final String model;
  final String sourceLanguage;
  final String targetLanguage;
  final double temperature;
}

abstract class WordTranslator {
  Future<TranslatorFields> translate(String word, TranslatorSettings settings);
  Future<String> testConnection(TranslatorSettings settings);
}

class OpenAiCompatibleTranslator implements WordTranslator {
  OpenAiCompatibleTranslator({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  String _base(TranslatorSettings settings) =>
      settings.baseUrl.replaceFirst(RegExp(r'/+$'), '');

  Uri _chatUri(TranslatorSettings settings) =>
      Uri.parse('${_base(settings)}/chat/completions');

  Map<String, String> _headers(TranslatorSettings settings) => {
    'Content-Type': 'application/json',
    if (settings.apiKey.isNotEmpty)
      'Authorization': 'Bearer ${settings.apiKey}',
  };

  @override
  Future<TranslatorFields> translate(
    String word,
    TranslatorSettings settings,
  ) async {
    final response = await _client.post(
      _chatUri(settings),
      headers: _headers(settings),
      body: jsonEncode({
        'model': settings.model,
        'temperature': settings.temperature,
        'stream': false,
        'response_format': {'type': 'json_object'},
        'messages': [
          {
            'role': 'system',
            'content': buildSystemPrompt(
              sourceLanguage: settings.sourceLanguage,
              targetLanguage: settings.targetLanguage,
            ),
          },
          {'role': 'user', 'content': 'Word: "$word"\nReturn the JSON now.'},
        ],
      }),
    );

    if (response.statusCode >= 400) {
      throw Exception(
        'AI request failed: HTTP ${response.statusCode} ${response.body}',
      );
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = decoded['choices'] as List<dynamic>?;
    final message = choices?.isNotEmpty == true
        ? (choices!.first as Map<String, dynamic>)['message']
              as Map<String, dynamic>?
        : null;
    final content = message?['content']?.toString();
    if (content == null) {
      throw Exception('AI response has no message content');
    }
    return TranslatorFields.fromJsonResponse(content);
  }

  @override
  Future<String> testConnection(TranslatorSettings settings) async {
    final response = await _client.post(
      _chatUri(settings),
      headers: _headers(settings),
      body: jsonEncode({
        'model': settings.model,
        'temperature': 0,
        'stream': false,
        'messages': [
          {'role': 'user', 'content': 'Reply with the single word: ok'},
        ],
      }),
    );
    if (response.statusCode >= 400) {
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = decoded['choices'] as List<dynamic>?;
    final message = choices?.isNotEmpty == true
        ? (choices!.first as Map<String, dynamic>)['message']
              as Map<String, dynamic>?
        : null;
    return (message?['content']?.toString() ?? 'connected').trim();
  }
}

class AiProviderProfile {
  const AiProviderProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.model,
    this.apiKey = '',
  });

  final String id;
  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;

  TranslatorSettings translationSettings({
    required String sourceLanguage,
    required String targetLanguage,
  }) => TranslatorSettings(
    baseUrl: baseUrl,
    apiKey: apiKey,
    model: model,
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
  );

  AiProviderProfile copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? model,
    String? apiKey,
  }) => AiProviderProfile(
    id: id ?? this.id,
    name: name ?? this.name,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'model': model,
  };

  factory AiProviderProfile.fromJson(Map<String, dynamic> json) =>
      AiProviderProfile(
        id: json['id'].toString(),
        name: json['name'].toString(),
        baseUrl: json['baseUrl'].toString(),
        model: json['model'].toString(),
      );
}

class ProviderTemplate {
  const ProviderTemplate(this.name, [this.baseUrl]);

  final String name;
  final String? baseUrl;
}

const providerTemplates = [
  ProviderTemplate('OpenAI', 'https://api.openai.com/v1'),
  ProviderTemplate('OpenRouter', 'https://openrouter.ai/api/v1'),
  ProviderTemplate('DeepInfra', 'https://api.deepinfra.com/v1/openai'),
  ProviderTemplate('DeepSeek', 'https://api.deepseek.com/v1'),
  ProviderTemplate('Groq', 'https://api.groq.com/openai/v1'),
  ProviderTemplate('Mistral', 'https://api.mistral.ai/v1'),
  ProviderTemplate('Ollama Cloud', 'https://ollama.com/v1'),
  ProviderTemplate('Custom endpoint'),
];

abstract class AppSettingsStore {
  Future<List<AiProviderProfile>> loadProviders();
  Future<void> saveProviders(List<AiProviderProfile> providers);
  Future<String?> loadSelectedProviderId();
  Future<void> saveSelectedProviderId(String? providerId);
  Future<String?> loadSourceLanguage();
  Future<void> saveSourceLanguage(String language);
  Future<String?> loadTargetLanguage();
  Future<void> saveTargetLanguage(String language);
}

class PersistedAppSettingsStore implements AppSettingsStore {
  PersistedAppSettingsStore({FlutterSecureStorage? secureStorage})
    : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const _providersKey = 'lexicard.providers.v1';
  static const _selectedProviderKey = 'lexicard.selectedProviderId.v1';
  static const _sourceLanguageKey = 'lexicard.sourceLanguage.v1';
  static const _targetLanguageKey = 'lexicard.targetLanguage.v1';
  static const _apiKeyPrefix = 'lexicard.providerApiKey.';

  final FlutterSecureStorage _secureStorage;

  @override
  Future<List<AiProviderProfile>> loadProviders() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_providersKey);
    var providers = <AiProviderProfile>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        providers = decoded
            .map(
              (item) => AiProviderProfile.fromJson(
                Map<String, dynamic>.from(item as Map<dynamic, dynamic>),
              ),
            )
            .where(
              (item) =>
                  item.id.trim().isNotEmpty &&
                  item.name.trim().isNotEmpty &&
                  item.baseUrl.trim().isNotEmpty &&
                  item.model.trim().isNotEmpty,
            )
            .toList();
      } catch (_) {
        providers = [];
      }
    }

    final withKeys = <AiProviderProfile>[];
    for (final provider in providers) {
      final apiKey = await _secureStorage.read(
        key: '$_apiKeyPrefix${provider.id}',
      );
      withKeys.add(provider.copyWith(apiKey: apiKey ?? ''));
    }
    return withKeys;
  }

  @override
  Future<void> saveProviders(List<AiProviderProfile> providers) async {
    final prefs = await SharedPreferences.getInstance();
    final previous = await loadProviders();
    final activeIds = providers.map((provider) => provider.id).toSet();
    for (final provider in previous) {
      if (!activeIds.contains(provider.id)) {
        await _secureStorage.delete(key: '$_apiKeyPrefix${provider.id}');
      }
    }
    for (final provider in providers) {
      if (provider.apiKey.isEmpty) {
        await _secureStorage.delete(key: '$_apiKeyPrefix${provider.id}');
      } else {
        await _secureStorage.write(
          key: '$_apiKeyPrefix${provider.id}',
          value: provider.apiKey,
        );
      }
    }
    await prefs.setString(
      _providersKey,
      jsonEncode(providers.map((provider) => provider.toJson()).toList()),
    );
  }

  @override
  Future<String?> loadSelectedProviderId() async =>
      (await SharedPreferences.getInstance()).getString(_selectedProviderKey);

  @override
  Future<void> saveSelectedProviderId(String? providerId) async {
    final prefs = await SharedPreferences.getInstance();
    if (providerId == null) {
      await prefs.remove(_selectedProviderKey);
    } else {
      await prefs.setString(_selectedProviderKey, providerId);
    }
  }

  @override
  Future<String?> loadSourceLanguage() async =>
      (await SharedPreferences.getInstance()).getString(_sourceLanguageKey);

  @override
  Future<void> saveSourceLanguage(String language) async =>
      (await SharedPreferences.getInstance()).setString(
        _sourceLanguageKey,
        language,
      );

  @override
  Future<String?> loadTargetLanguage() async =>
      (await SharedPreferences.getInstance()).getString(_targetLanguageKey);

  @override
  Future<void> saveTargetLanguage(String language) async =>
      (await SharedPreferences.getInstance()).setString(
        _targetLanguageKey,
        language,
      );
}

class InMemoryAppSettingsStore implements AppSettingsStore {
  InMemoryAppSettingsStore({
    List<AiProviderProfile>? providers,
    this._selectedProviderId,
    this._sourceLanguage,
    this._targetLanguage,
  }) : _providers = List.of(providers ?? const []);

  List<AiProviderProfile> _providers;
  String? _selectedProviderId;
  String? _sourceLanguage;
  String? _targetLanguage;

  @override
  Future<List<AiProviderProfile>> loadProviders() async => List.of(_providers);

  @override
  Future<void> saveProviders(List<AiProviderProfile> providers) async {
    _providers = List.of(providers);
  }

  @override
  Future<String?> loadSelectedProviderId() async => _selectedProviderId;

  @override
  Future<void> saveSelectedProviderId(String? providerId) async {
    _selectedProviderId = providerId;
  }

  @override
  Future<String?> loadSourceLanguage() async => _sourceLanguage;

  @override
  Future<void> saveSourceLanguage(String language) async {
    _sourceLanguage = language;
  }

  @override
  Future<String?> loadTargetLanguage() async => _targetLanguage;

  @override
  Future<void> saveTargetLanguage(String language) async {
    _targetLanguage = language;
  }
}

class LexiCardApp extends StatelessWidget {
  const LexiCardApp({required this.translator, this.settingsStore, super.key});

  final WordTranslator translator;
  final AppSettingsStore? settingsStore;

  @override
  Widget build(BuildContext context) {
    const panel = Color(0xFF111111);
    const border = BorderSide(color: Color(0x33FFFFFF));
    const radius = BorderRadius.all(Radius.circular(16));
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'WordCard',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.black,
        colorScheme: const ColorScheme.dark(
          primary: Colors.white,
          onPrimary: Colors.black,
          secondary: Colors.white,
          onSecondary: Colors.black,
          surface: panel,
          onSurface: Colors.white,
          error: Color(0xFFFFB4AB),
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(fontSize: 17, height: 1.4),
          bodyMedium: TextStyle(fontSize: 15, height: 1.4),
          titleLarge: TextStyle(fontWeight: FontWeight.w700),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          surfaceTintColor: Colors.black,
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w700,
          ),
        ),
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: panel,
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          border: OutlineInputBorder(borderSide: border, borderRadius: radius),
          enabledBorder: OutlineInputBorder(
            borderSide: border,
            borderRadius: radius,
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: Colors.white, width: 1.5),
            borderRadius: radius,
          ),
          labelStyle: TextStyle(color: Colors.white70),
          floatingLabelStyle: TextStyle(color: Colors.white),
          hintStyle: TextStyle(color: Colors.white38),
        ),
        cardTheme: const CardThemeData(
          color: panel,
          surfaceTintColor: panel,
          elevation: 0,
          shape: RoundedRectangleBorder(side: border, borderRadius: radius),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(0, 52)),
            backgroundColor: const WidgetStatePropertyAll(Colors.white),
            foregroundColor: const WidgetStatePropertyAll(Colors.black),
            textStyle: const WidgetStatePropertyAll(
              TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: radius),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
            foregroundColor: const WidgetStatePropertyAll(Colors.white),
            side: const WidgetStatePropertyAll(border),
            shape: const WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: radius),
            ),
          ),
        ),
        dividerTheme: const DividerThemeData(
          color: Color(0x24FFFFFF),
          space: 1,
        ),
        textButtonTheme: const TextButtonThemeData(
          style: ButtonStyle(
            foregroundColor: WidgetStatePropertyAll(Colors.white),
          ),
        ),
      ),
      home: TranslatorHome(
        translator: translator,
        settingsStore: settingsStore ?? PersistedAppSettingsStore(),
      ),
    );
  }
}

class TranslatorHome extends StatefulWidget {
  const TranslatorHome({
    required this.translator,
    required this.settingsStore,
    super.key,
  });

  final WordTranslator translator;
  final AppSettingsStore settingsStore;

  @override
  State<TranslatorHome> createState() => _TranslatorHomeState();
}

class _TranslatorHomeState extends State<TranslatorHome> {
  final _word = TextEditingController();

  List<AiProviderProfile> _providers = [];
  String? _selectedProviderId;
  String _sourceLanguage = defaultSourceLanguage;
  String _targetLanguage = defaultTargetLanguage;
  TranslatorFields? _fields;
  String? _status;
  bool _loading = false;
  bool _settingsLoading = true;

  AiProviderProfile? get _selectedProvider =>
      _providers.where((item) => item.id == _selectedProviderId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final providers = await widget.settingsStore.loadProviders();
    final selectedProviderId = await widget.settingsStore
        .loadSelectedProviderId();
    final sourceLanguage = await widget.settingsStore.loadSourceLanguage();
    final targetLanguage = await widget.settingsStore.loadTargetLanguage();
    if (!mounted) return;
    setState(() {
      _providers = providers;
      _selectedProviderId =
          providers.any((provider) => provider.id == selectedProviderId)
          ? selectedProviderId
          : providers.firstOrNull?.id;
      _sourceLanguage = sourceLanguages.contains(sourceLanguage)
          ? sourceLanguage!
          : defaultSourceLanguage;
      _targetLanguage = translationLanguages.contains(targetLanguage)
          ? targetLanguage!
          : defaultTargetLanguage;
      _settingsLoading = false;
    });
  }

  Future<void> _openSettings() async {
    final result = await Navigator.of(context).push<AppSettingsResult>(
      MaterialPageRoute(
        builder: (context) => SettingsPage(
          providers: _providers,
          selectedProviderId: _selectedProviderId,
          sourceLanguage: _sourceLanguage,
          targetLanguage: _targetLanguage,
          settingsStore: widget.settingsStore,
          translator: widget.translator,
        ),
      ),
    );
    if (!mounted) return;
    if (result == null) {
      await _loadSettings();
      if (!mounted) return;
      setState(() {
        _fields = null;
        _status = null;
      });
      return;
    }
    setState(() {
      _providers = result.providers;
      _selectedProviderId = result.selectedProviderId;
      _sourceLanguage = result.sourceLanguage;
      _targetLanguage = result.targetLanguage;
      _fields = null;
      _status = null;
    });
  }

  Future<void> _translate() async {
    final provider = _selectedProvider;
    if (_loading || provider == null) return;
    final word = _word.text.trim();
    if (word.isEmpty) {
      setState(() => _status = 'Type a word first.');
      return;
    }
    setState(() {
      _loading = true;
      _status = null;
      _fields = null;
    });
    final settings = provider.translationSettings(
      sourceLanguage: _sourceLanguage,
      targetLanguage: _targetLanguage,
    );
    bool isCurrent() =>
        mounted &&
        identical(provider, _selectedProvider) &&
        settings.sourceLanguage == _sourceLanguage &&
        settings.targetLanguage == _targetLanguage;

    try {
      final result = await widget.translator.translate(word, settings);
      if (isCurrent()) setState(() => _fields = result);
    } catch (error) {
      if (isCurrent()) setState(() => _status = error.toString());
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _copyDefinition() async {
    final fields = _fields;
    if (fields == null) return;
    await Clipboard.setData(
      ClipboardData(
        text: fields.toDisplayText(
          sourceLanguage: _sourceLanguage,
          targetLanguage: _targetLanguage,
        ),
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Copied'),
            duration: Duration(seconds: 1),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canTranslate = _selectedProvider != null;
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            key: const Key('settings-button'),
            onPressed: _settingsLoading ? null : _openSettings,
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_settingsLoading)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  Text(
                    '$_sourceLanguage → $_targetLanguage',
                    semanticsLabel:
                        'Translate from $_sourceLanguage to $_targetLanguage',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('word-input'),
                    controller: _word,
                    autofocus: canTranslate,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      labelText: 'Word',
                      hintText: 'Enter a word',
                    ),
                    onSubmitted: (_) => _translate(),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    key: const Key('translate-button'),
                    onPressed: !canTranslate || _loading ? null : _translate,
                    child: Text(_loading ? 'Translating…' : 'Translate'),
                  ),
                  if (!canTranslate) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      key: const Key('setup-provider-button'),
                      onPressed: _openSettings,
                      child: const Text('Set up a provider to translate'),
                    ),
                  ],
                ],
                if (_status != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('status-text'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF111111),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _status!,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                ],
                if (_fields != null) ...[
                  const SizedBox(height: 22),
                  DefinitionBlock(
                    fields: _fields!,
                    sourceLanguage: _sourceLanguage,
                    targetLanguage: _targetLanguage,
                    onCopy: _copyDefinition,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AppSettingsResult {
  const AppSettingsResult({
    required this.providers,
    required this.selectedProviderId,
    required this.sourceLanguage,
    required this.targetLanguage,
  });

  final List<AiProviderProfile> providers;
  final String? selectedProviderId;
  final String sourceLanguage;
  final String targetLanguage;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    required this.providers,
    required this.selectedProviderId,
    required this.sourceLanguage,
    required this.targetLanguage,
    required this.settingsStore,
    required this.translator,
    super.key,
  });

  final List<AiProviderProfile> providers;
  final String? selectedProviderId;
  final String sourceLanguage;
  final String targetLanguage;
  final AppSettingsStore settingsStore;
  final WordTranslator translator;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late List<AiProviderProfile> _providers;
  String? _selectedProviderId;
  late String _sourceLanguage;
  late String _targetLanguage;
  bool _saving = false;
  bool _testing = false;
  Future<bool>? _saveInProgress;
  String? _error;
  String? _connectionStatus;

  AiProviderProfile? get _activeProvider =>
      _providers.where((item) => item.id == _selectedProviderId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _providers = List.of(widget.providers);
    _selectedProviderId = widget.selectedProviderId;
    _sourceLanguage = widget.sourceLanguage;
    _targetLanguage = widget.targetLanguage;
  }

  Future<bool> _persistSettings() {
    final activeSave = _saveInProgress;
    if (activeSave != null) return activeSave;

    final save = _performSave();
    _saveInProgress = save;
    save.then((_) {
      if (identical(_saveInProgress, save)) {
        _saveInProgress = null;
      }
    });
    return save;
  }

  Future<bool> _performSave() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final providers = List<AiProviderProfile>.of(_providers);
    final selectedProviderId = _selectedProviderId;
    final sourceLanguage = _sourceLanguage;
    final targetLanguage = _targetLanguage;
    try {
      await widget.settingsStore.saveProviders(providers);
      await widget.settingsStore.saveSelectedProviderId(selectedProviderId);
      await widget.settingsStore.saveSourceLanguage(sourceLanguage);
      await widget.settingsStore.saveTargetLanguage(targetLanguage);
      if (mounted) {
        setState(() => _saving = false);
      }
      return true;
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save settings: $error';
        });
      }
      return false;
    }
  }

  Future<void> _saveAndClose() async {
    if (!await _persistSettings() || !mounted) return;
    Navigator.of(context).pop(
      AppSettingsResult(
        providers: _providers,
        selectedProviderId: _selectedProviderId,
        sourceLanguage: _sourceLanguage,
        targetLanguage: _targetLanguage,
      ),
    );
  }

  Future<void> _upsertProvider([AiProviderProfile? provider]) async {
    if (_saving) return;
    ProviderTemplate? template;
    if (provider == null) {
      template = await Navigator.of(context).push<ProviderTemplate>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => const _ProviderPicker(),
        ),
      );
      if (!mounted || template == null) return;
    } else {
      template = providerTemplates
          .where(
            (item) =>
                item.baseUrl == provider.baseUrl && item.name == provider.name,
          )
          .firstOrNull;
    }
    final result = await showDialog<AiProviderProfile>(
      context: context,
      builder: (context) =>
          ProviderEditorDialog(provider: provider, template: template),
    );
    if (result == null || !mounted) return;
    setState(() {
      _connectionStatus = null;
      if (_providers.every((item) => item.id != result.id)) {
        _providers = [..._providers, result];
        _selectedProviderId = result.id;
      } else {
        _providers = [
          for (final item in _providers) item.id == result.id ? result : item,
        ];
      }
    });
    await _persistSettings();
  }

  Future<void> _selectProvider(String? providerId) async {
    if (_saving || providerId == null || providerId == _selectedProviderId) {
      return;
    }
    setState(() {
      _selectedProviderId = providerId;
      _connectionStatus = null;
    });
    await _persistSettings();
  }

  Future<void> _testApi(AiProviderProfile provider) async {
    setState(() {
      _testing = true;
      _connectionStatus = 'Testing connection…';
    });
    final settings = provider.translationSettings(
      sourceLanguage: _sourceLanguage,
      targetLanguage: _targetLanguage,
    );
    String status;
    try {
      await widget.translator.testConnection(settings);
      status = 'Connection OK.';
    } catch (error) {
      status = 'Connection failed: $error';
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      if (identical(provider, _activeProvider)) _connectionStatus = status;
    });
  }

  Future<void> _pickLanguage({required bool source}) async {
    final selected = source ? _sourceLanguage : _targetLanguage;
    final language = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => LanguagePicker(
          title: source ? 'Translate from' : 'Translate to',
          languages: source ? sourceLanguages : translationLanguages,
          selected: selected,
        ),
      ),
    );
    if (!mounted || language == null || language == selected) return;
    setState(() {
      if (source) {
        _sourceLanguage = language;
      } else {
        _targetLanguage = language;
      }
    });
    await _persistSettings();
  }

  Widget _languageTile({required bool source}) => ListTile(
    key: Key(
      source
          ? 'settings-source-language-selector'
          : 'settings-target-language-selector',
    ),
    enabled: !_saving,
    shape: Theme.of(context).cardTheme.shape,
    tileColor: Theme.of(context).colorScheme.surface,
    title: Text(source ? 'Translate from' : 'Translate to'),
    subtitle: Text(source ? _sourceLanguage : _targetLanguage),
    trailing: const Icon(Icons.chevron_right),
    onTap: _saving ? null : () => _pickLanguage(source: source),
  );

  Future<void> _deleteProvider(AiProviderProfile provider) async {
    if (_saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${provider.name}?'),
        content: const Text(
          'This removes the provider and its saved API key from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('confirm-remove-provider'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _providers = _providers.where((item) => item.id != provider.id).toList();
      _selectedProviderId = _providers.firstOrNull?.id;
      _connectionStatus = null;
    });
    await _persistSettings();
  }

  @override
  Widget build(BuildContext context) {
    final activeProvider = _activeProvider;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          IconButton(
            key: const Key('save-settings-button'),
            onPressed: _saving ? null : _saveAndClose,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            tooltip: 'Done',
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            _languageTile(source: true),
            const SizedBox(height: 8),
            _languageTile(source: false),
            const SizedBox(height: 24),
            Text('Providers', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (activeProvider == null)
              const Text('No providers yet. Add one to start translating.')
            else ...[
              KeyedSubtree(
                key: ValueKey(_selectedProviderId),
                child: DropdownButtonFormField<String>(
                  key: const Key('active-provider-selector'),
                  initialValue: _selectedProviderId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Active provider',
                  ),
                  items: [
                    for (final provider in _providers)
                      DropdownMenuItem(
                        value: provider.id,
                        child: Text(
                          provider.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving ? null : _selectProvider,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    key: const Key('test-api-button'),
                    onPressed: _saving || _testing
                        ? null
                        : () => _testApi(activeProvider),
                    child: const Text('Test connection'),
                  ),
                  TextButton(
                    key: const Key('edit-provider-button'),
                    onPressed: _saving
                        ? null
                        : () => _upsertProvider(activeProvider),
                    child: const Text('Edit'),
                  ),
                  TextButton(
                    key: const Key('remove-provider-button'),
                    onPressed: _saving
                        ? null
                        : () => _deleteProvider(activeProvider),
                    child: const Text('Remove'),
                  ),
                ],
              ),
              if (_connectionStatus != null)
                Semantics(liveRegion: true, child: Text(_connectionStatus!)),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('add-provider-button'),
              onPressed: _saving ? null : () => _upsertProvider(),
              icon: const Icon(Icons.add),
              label: const Text('Add provider'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, key: const Key('settings-error-text')),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProviderPicker extends StatelessWidget {
  const _ProviderPicker();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add provider')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                for (final template in providerTemplates)
                  ListTile(
                    title: Text(template.name),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(context, template),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ProviderEditorDialog extends StatefulWidget {
  const ProviderEditorDialog({this.provider, this.template, super.key});

  final AiProviderProfile? provider;
  final ProviderTemplate? template;

  @override
  State<ProviderEditorDialog> createState() => _ProviderEditorDialogState();
}

class _ProviderEditorDialogState extends State<ProviderEditorDialog> {
  late final TextEditingController _name;
  late final TextEditingController _baseUrl;
  late final TextEditingController _model;
  late final TextEditingController _apiKey;
  late final String _savedApiKey;
  String? _error;

  bool get _isPreset => widget.template?.baseUrl != null;

  @override
  void initState() {
    super.initState();
    final provider = widget.provider;
    _savedApiKey = provider?.apiKey ?? '';
    _name = TextEditingController(
      text: provider?.name ?? (_isPreset ? widget.template!.name : ''),
    );
    _baseUrl = TextEditingController(
      text: provider?.baseUrl ?? widget.template?.baseUrl ?? '',
    );
    _model = TextEditingController(text: provider?.model ?? '');
    _apiKey = TextEditingController();
  }

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final baseUrl = _baseUrl.text.trim().replaceFirst(RegExp(r'/+$'), '');
    final model = _model.text.trim();
    final typedApiKey = _apiKey.text.trim();
    final savedBaseUrl = widget.provider?.baseUrl.replaceFirst(
      RegExp(r'/+$'),
      '',
    );
    final apiKey = typedApiKey.isEmpty && baseUrl == savedBaseUrl
        ? _savedApiKey
        : typedApiKey;
    final uri = Uri.tryParse(baseUrl);
    if (name.isEmpty || baseUrl.isEmpty || model.isEmpty) {
      setState(
        () => _error = _isPreset
            ? 'Enter a model ID.'
            : 'Enter a name, base URL, and model ID.',
      );
      return;
    }
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !(uri.scheme == 'https' || uri.scheme == 'http')) {
      setState(
        () => _error =
            'Enter a valid HTTP or HTTPS base URL without a query or fragment.',
      );
      return;
    }
    if (_isPreset && apiKey.isEmpty) {
      setState(() => _error = 'Enter an API key for ${widget.template!.name}.');
      return;
    }
    Navigator.of(context).pop(
      AiProviderProfile(
        id:
            widget.provider?.id ??
            'provider-${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        baseUrl: baseUrl,
        model: model,
        apiKey: apiKey,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.black,
      surfaceTintColor: Colors.black,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Color(0x33FFFFFF)),
        borderRadius: BorderRadius.circular(20),
      ),
      title: Text(
        widget.provider != null
            ? 'Edit ${widget.provider!.name}'
            : _isPreset
            ? 'Set up ${widget.template!.name}'
            : 'Add custom provider',
      ),
      content: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: FocusTraversalGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_isPreset) ...[
                TextField(
                  key: const Key('provider-name-input'),
                  controller: _name,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('provider-base-url-input'),
                  controller: _baseUrl,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Base URL',
                    hintText: 'https://api.example.com/v1',
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                key: const Key('provider-model-input'),
                controller: _model,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Model ID'),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('provider-api-key-input'),
                controller: _apiKey,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: _isPreset ? 'API key' : 'API key (optional)',
                  hintText: _savedApiKey.isEmpty
                      ? null
                      : 'Leave blank to keep saved key',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, key: const Key('provider-editor-error-text')),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('save-provider-button'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class DefinitionBlock extends StatelessWidget {
  const DefinitionBlock({
    required this.fields,
    required this.sourceLanguage,
    required this.targetLanguage,
    required this.onCopy,
    super.key,
  });

  final TranslatorFields fields;
  final String sourceLanguage;
  final String targetLanguage;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final sourceDirection = languageDirection(sourceLanguage);
    final sections = [
      _DefinitionSection(
        label: 'Definition',
        value: fields.definition,
        textDirection: sourceDirection,
      ),
      _DefinitionSection(
        label: 'Importance',
        value: '${fields.importance} / 10',
      ),
      _DefinitionSection(
        label: targetLanguage,
        value: fields.translation,
        textDirection: languageDirection(targetLanguage),
        emphasized: true,
      ),
      _DefinitionSection(
        label: 'Origin',
        value: fields.formedFrom,
        textDirection: sourceDirection,
      ),
      _DefinitionSection(
        label: 'Example',
        value: fields.sentence,
        textDirection: sourceDirection,
      ),
    ];

    return Card(
      key: const Key('definition-block'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Result',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  key: const Key('copy-definition-button'),
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_outlined),
                  tooltip: 'Copy',
                ),
              ],
            ),
            for (var index = 0; index < sections.length; index++) ...[
              sections[index],
              if (index < sections.length - 1) const Divider(),
            ],
          ],
        ),
      ),
    );
  }
}

class _DefinitionSection extends StatelessWidget {
  const _DefinitionSection({
    required this.label,
    required this.value,
    this.textDirection,
    this.emphasized = false,
  });

  final String label;
  final String value;
  final TextDirection? textDirection;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Colors.white54,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 5),
          SelectableText(
            value,
            textDirection: textDirection,
            style: TextStyle(
              fontSize: emphasized ? 20 : 17,
              fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
