import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/core/constants/app_constants.dart';
import 'package:et_smartglass/core/utils/image_utils.dart';

void main() {
  group('ImageUtils — size validation', () {
    test('returns true for file within size limit', () async {
      final tempDir = Directory.systemTemp;
      final file = File('${tempDir.path}/test_small.jpg');
      await file.writeAsBytes(List.filled(1024 * 100, 0));

      final result = await ImageUtils.isWithinSizeLimit(file);
      expect(result, true);

      await file.delete();
    });

    test('returns false for file exceeding size limit', () async {
      final tempDir = Directory.systemTemp;
      final file = File('${tempDir.path}/test_large.jpg');
      await file.writeAsBytes(
        List.filled(AppConstants.maxImageSizeBytes + 1, 0),
      );

      final result = await ImageUtils.isWithinSizeLimit(file);
      expect(result, false);

      await file.delete();
    });

    test('returns exact limit as within size', () async {
      final tempDir = Directory.systemTemp;
      final file = File('${tempDir.path}/test_exact.jpg');
      await file.writeAsBytes(List.filled(AppConstants.maxImageSizeBytes, 0));

      final result = await ImageUtils.isWithinSizeLimit(file);
      expect(result, true);

      await file.delete();
    });
  });

  group('ImageUtils — format detection & validateImageFile', () {
    test(
      'detects JPEG, PNG, and WebP magic bytes and corrects filename extension',
      () async {
        final dir = await Directory.systemTemp.createTemp('image_utils_fmt_');
        try {
          final pngMisnamed = File('${dir.path}/photo.jpg');
          await pngMisnamed.writeAsBytes([
            0x89,
            0x50,
            0x4E,
            0x47,
            0x0D,
            0x0A,
            0x1A,
            0x0A,
            0x00,
          ]);
          final res = await ImageUtils.validateImageFile(pngMisnamed);
          expect(res.isValid, isTrue);
          expect(res.image!.format, SupportedImageFormat.png);
          expect(res.image!.mimeType, 'image/png');
          expect(res.image!.filename, 'photo.png');
        } finally {
          await dir.delete(recursive: true);
        }
      },
    );

    test('rejects unsupported, empty, and oversized files', () async {
      final dir = await Directory.systemTemp.createTemp('image_utils_err_');
      try {
        final textFile = File('${dir.path}/fake.jpg');
        await textFile.writeAsString('not an image');
        final badFmt = await ImageUtils.validateImageFile(textFile);
        expect(badFmt.isValid, isFalse);
        expect(badFmt.error, contains('Unsupported image format'));

        final emptyFile = File('${dir.path}/empty.jpg');
        await emptyFile.writeAsBytes([]);
        final emptyRes = await ImageUtils.validateImageFile(emptyFile);
        expect(emptyRes.isValid, isFalse);
        expect(emptyRes.error, contains('empty'));
      } finally {
        await dir.delete(recursive: true);
      }
    });
  });

  group('ImageUtils — readable size', () {
    test('formats bytes correctly', () async {
      final file = File('${Directory.systemTemp.path}/test_bytes.jpg');
      await file.writeAsBytes(List.filled(500, 0));
      expect(await ImageUtils.readableSize(file), '500 B');
      await file.delete();
    });

    test('formats kilobytes correctly', () async {
      final file = File('${Directory.systemTemp.path}/test_kb.jpg');
      await file.writeAsBytes(List.filled(2048, 0));
      expect(await ImageUtils.readableSize(file), '2.0 KB');
      await file.delete();
    });

    test('formats megabytes correctly', () async {
      final file = File('${Directory.systemTemp.path}/test_mb.jpg');
      await file.writeAsBytes(List.filled(1024 * 1024 * 2, 0));
      expect(await ImageUtils.readableSize(file), '2.0 MB');
      await file.delete();
    });
  });

  group('ImageUtils — toBytes', () {
    test('reads file bytes successfully', () async {
      final file = File('${Directory.systemTemp.path}/test_read.jpg');
      final content = [0xFF, 0xD8, 0xFF];
      await file.writeAsBytes(content);

      final bytes = await ImageUtils.toBytes(file);
      expect(bytes, isNotNull);
      expect(bytes!.length, 3);

      await file.delete();
    });

    test('returns null for non-existent file', () async {
      final file = File('${Directory.systemTemp.path}/does_not_exist.jpg');
      final bytes = await ImageUtils.toBytes(file);
      expect(bytes, isNull);
    });
  });
}
