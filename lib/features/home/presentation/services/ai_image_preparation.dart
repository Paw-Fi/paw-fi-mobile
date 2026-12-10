import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:moneko/core/utils/image_compressor.dart';

/// Images at or below this size (typical in-app camera captures and already
/// compact photos) are sent unchanged.
const int kAiImageCompressionThresholdBytes = 1024 * 1024;

/// Analysis preset for larger photos and shared images. The compressor scales
/// only when the shorter edge exceeds [ImageCompressConfig.maxDimension], to
/// exactly that edge, and never upscales. A tall receipt or long screenshot
/// therefore keeps its full width (the axis its text depends on), while a
/// 12–48 MP gallery photo is reduced to a 2048 px short edge. EXIF orientation
/// is applied before encoding. JPEG quality stays above the stored-receipt
/// preset (80) so the later receipt upload does not compound visible loss.
const ImageCompressConfig kAiAnalysisImageConfig = ImageCompressConfig(
  quality: 88,
  maxDimension: 2048,
  preferredFormat: CompressFormat.jpeg,
);

typedef AiImageCompressor = Future<Uint8List> Function(File file);

class PreparedAiImage {
  const PreparedAiImage({required this.bytes, required this.contentType});

  final Uint8List bytes;
  final String contentType;
}

Future<Uint8List> _compressForAnalysis(File file) =>
    ImageCompressor.compressFile(file, config: kAiAnalysisImageConfig);

/// Reads an AI analysis image and, when it is large, re-encodes it with
/// [kAiAnalysisImageConfig]. Any compression failure, or a result that is not
/// smaller, keeps the original bytes and content type.
Future<PreparedAiImage> prepareAiAnalysisImage(
  File file, {
  required String originalContentType,
  AiImageCompressor compress = _compressForAnalysis,
  int thresholdBytes = kAiImageCompressionThresholdBytes,
}) async {
  final original = await file.readAsBytes();
  final unchanged = PreparedAiImage(
    bytes: original,
    contentType: originalContentType,
  );
  if (original.length <= thresholdBytes) return unchanged;
  try {
    final compressed = await compress(file);
    if (compressed.isEmpty || compressed.length >= original.length) {
      return unchanged;
    }
    return PreparedAiImage(bytes: compressed, contentType: 'image/jpeg');
  } catch (_) {
    return unchanged;
  }
}
