import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('production source has no AnkiConnect or Obsidian integration', () {
    final productionFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    final source = productionFiles
        .map((file) => file.readAsStringSync())
        .join('\n');

    expect(source.toLowerCase(), isNot(contains('ankiconnect')));
    expect(source.toLowerCase(), isNot(contains('obsidian')));
  });

  test('iOS icon catalog contains correctly sized RGB PNGs', () async {
    expect(File('assets/branding/WordCard-icon.svg').existsSync(), isTrue);

    final iconDir = Directory('ios/Runner/Assets.xcassets/AppIcon.appiconset');
    final contents = File('${iconDir.path}/Contents.json');
    final decoded =
        jsonDecode(contents.readAsStringSync()) as Map<String, dynamic>;
    final images = (decoded['images'] as List).cast<Map<String, dynamic>>();
    expect(images.map((entry) => entry['idiom']), contains('ios-marketing'));
    const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

    for (final entry in images) {
      final filename = entry['filename'] as String;
      final expectedSize = _renderedSize(
        entry['size'] as String,
        entry['scale'] as String,
      );
      final file = File('${iconDir.path}/$filename');
      expect(file.existsSync(), isTrue, reason: '$filename is missing');
      final bytes = file.readAsBytesSync();
      expect(bytes.take(pngSignature.length), orderedEquals(pngSignature));
      expect(bytes[25], 2, reason: '$filename must be RGB without alpha');

      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          expect(
            (image.width, image.height),
            (expectedSize, expectedSize),
            reason: filename,
          );
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
  });
}

int _renderedSize(String size, String scale) {
  final points = double.parse(size.split('x').first);
  final multiplier = int.parse(scale.replaceAll('x', ''));
  return (points * multiplier).round();
}
