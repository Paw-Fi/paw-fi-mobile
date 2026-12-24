import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

/// Storage configuration for Supabase
class StorageConfig {
  /// Public storage bucket name for household images
  static const String publicBucket = 'public';

  /// Maximum file size in bytes (5MB)
  static const int maxFileSizeBytes = 5 * 1024 * 1024;

  /// Allowed image formats
  static const List<String> allowedImageFormats = [
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.heic',
    '.heif',
  ];

  /// Storage paths
  static const String householdCoversPath = 'household-covers';
  static const String userAvatarsPath = 'user-avatars';
  static const String walletLogosPath = 'wallet-logos';
  static const String pocketLogosPath = 'pocket-logos';

  /// Name of a new receipt file. A receipt is opened through its public link,
  /// so the name is random: it cannot be guessed from the time of the upload.
  static String newReceiptFileName() => '${const Uuid().v4()}.jpg';

  /// Name of a receipt file that is uploaded from the outbox. A retry of the
  /// same mutation has to find the file an earlier attempt uploaded, so the
  /// name is not drawn again. It is derived from the mutation and the image,
  /// and cannot be worked out without the image.
  static String queuedReceiptFileName(String? mutationKey, List<int> image) {
    final imageDigest = sha256.convert(image);
    return '${sha256.convert(utf8.encode('${mutationKey ?? ''}:$imageDigest'))}.jpg';
  }

  /// Validates if file extension is allowed
  static bool isAllowedFormat(String filename) {
    final extension = filename.toLowerCase();
    return allowedImageFormats.any((format) => extension.endsWith(format));
  }

  /// Validates if file size is within limits
  static bool isValidFileSize(int fileSizeBytes) {
    return fileSizeBytes <= maxFileSizeBytes;
  }

  /// Gets formatted file size string
  static String getFileSizeString(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    } else if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    } else {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
  }
}
