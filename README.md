# WordCard for iOS

WordCard is a standalone Flutter vocabulary app for iOS. Look up a word in your chosen source language, translate it, and preview or copy the resulting vocabulary card. It does not connect to Anki or other study apps.

## MVP scope

- iOS Flutter app.
- Searchable source and target language pickers in Settings, alongside the AI providers.
- OpenAI-compatible chat-completions provider profiles:
  - Provider name
  - Base URL
  - Model
  - API key saved in secure device storage
- Provider and language changes saved immediately
- Strict AI response schema:
  - `definition`
  - `importance` from 1 to 10
  - `translation`
  - `formed_from`
  - `sentence`
- On-device preview of the five fields.
- No card pushing, no deck management, no vault/file integration.

## Translation languages

Use **Settings → Translate from** and **Translate to** to choose from more than 50 languages. The default is English → Russian. Choose **Auto-detect** as the source if you want the model to infer the input language. The card's definition, origin, and example are written in the source language; the translation is written in the target language. Translation and detection quality depend on your chosen model.

## Default AI settings

The app defaults to OpenRouter-compatible settings:

- Base URL: `https://openrouter.ai/api/v1`
- Model: `anthropic/claude-3.5-sonnet`

You can change these in the app settings screen, select Ollama, or add any custom OpenAI-compatible provider.

## Local verification

```bash
flutter pub get
flutter analyze
flutter test
```

## iOS IPA

The editable app icon is [`assets/branding/WordCard-icon.svg`](assets/branding/WordCard-icon.svg). Xcode uses the opaque PNGs in `ios/Runner/Assets.xcassets/AppIcon.appiconset/`. When updating the artwork, regenerate the PNGs at the sizes specified in the catalog's `Contents.json`.

The [**WordCard iOS IPA** workflow](.github/workflows/ios-ipa.yml) runs on pushes to `main`. To run it manually, open **Actions → WordCard iOS IPA → Run workflow** on GitHub. It builds an unsigned test app with:

- Display name: `WordCard Autosave`
- Bundle identifier: `com.vestitsky.lexicard.autosave`
- Build number: the unique GitHub Actions run number
- IPA name: `WordCard-Autosave-vVERSION-runNUMBER-COMMIT-unsigned.ipa`

Download versioned unsigned IPAs from [GitHub Releases](https://github.com/AlexeyTkachev103/WordCard/releases). For an individual CI build, download the `WordCard-autosave-ios` artifact from the successful run's **Artifacts** section, or use the GitHub CLI:

```bash
gh run list --workflow ios-ipa.yml
gh run download RUN_ID --name WordCard-autosave-ios --dir output
```

The separate bundle identifier makes iOS and re-signing tools recognize this test build as a different app. Its data is separate from the original `com.vestitsky.lexicard` app. Future autosave test builds keep this identifier so their data can persist across upgrades.

The unsigned IPA cannot be installed directly on a physical iPhone. Sign it with valid signing and provisioning before sideloading. TestFlight also requires an appropriately signed build.

## License

WordCard is available under the [MIT License](LICENSE).
