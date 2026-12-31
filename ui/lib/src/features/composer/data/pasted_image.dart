import "dart:typed_data";

import "package:flutter/services.dart" show KeyboardInsertedContent;
import "package:image_picker/image_picker.dart" show XFile;

/// Image MIME types requested from Android keyboards via
/// `ContentInsertionConfiguration`. Lists concrete formats (required by
/// Flutter's debug assertion in `EditableTextState.insertContent`) alongside
/// `image/*` for keyboards that check the wildcard.
const imagePasteMimeTypes = <String>[
  "image/png",
  "image/jpeg",
  "image/jpg",
  "image/gif",
  "image/webp",
  "image/bmp",
  "image/heic",
  "image/heif",
  "image/avif",
  "image/tiff",
  "image/*",
];

/// Normalizes a MIME type by trimming whitespace, stripping parameters (such
/// as `; charset=...`), lowercasing, and canonicalizing common aliases.
String? normalizeMimeType(String? raw) {
  if (raw == null) return null;
  final String head = raw.split(";").first.trim().toLowerCase();
  if (head.isEmpty) return null;
  return switch (head) {
    "image/jpg" => "image/jpeg",
    "image/x-png" => "image/png",
    _ => head,
  };
}

/// Sniffs common raster image formats from magic bytes when a platform
/// supplies a wildcard (`image/*`) or empty MIME type.
String? sniffImageMime(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return "image/png";
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return "image/jpeg";
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
    return "image/gif";
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return "image/webp";
  }
  if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
    return "image/bmp";
  }
  if (bytes.length >= 12 &&
      bytes[4] == 0x66 &&
      bytes[5] == 0x74 &&
      bytes[6] == 0x79 &&
      bytes[7] == 0x70) {
    final brand = String.fromCharCodes(bytes.sublist(8, 12));
    return switch (brand) {
      "avif" || "avis" => "image/avif",
      "heic" || "heix" || "mif1" || "msf1" => "image/heic",
      "heif" || "hevc" || "hevx" => "image/heif",
      _ => null,
    };
  }
  return null;
}

/// Resolves a concrete `image/*` MIME type for pasted bytes, or `null` when
/// [declared] is an unsupported non-image type or the image type cannot be
/// determined.
String? resolvePastedImageMime(String? declared, Uint8List bytes) {
  final String? normalized = normalizeMimeType(declared);
  if (normalized == null) return sniffImageMime(bytes);
  if (!normalized.startsWith("image/")) return null;
  if (normalized == "image/*") return sniffImageMime(bytes);
  final String subtype = normalized.substring("image/".length);
  if (subtype.isEmpty || subtype.contains("*")) return null;
  return normalized;
}

/// Canonical file extension (without leading dot) for an image MIME type.
String extensionForImageMime(String mimeType) =>
    switch (normalizeMimeType(mimeType)) {
      "image/jpeg" => "jpg",
      "image/png" => "png",
      "image/gif" => "gif",
      "image/webp" => "webp",
      "image/heic" => "heic",
      "image/heif" => "heif",
      "image/avif" => "avif",
      "image/bmp" => "bmp",
      "image/tiff" => "tiff",
      "image/svg+xml" => "svg",
      _ => "img",
    };

String? _cleanName(String? raw) {
  if (raw == null) return null;
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final String base = trimmed.split(RegExp(r"[/\\]")).last.trim();
  if (base.isEmpty || base == "." || base == "..") return null;
  return base;
}

final _hasExtension = RegExp(r"\.[a-z0-9]{1,8}$", caseSensitive: false);

/// Derives a safe display filename for a pasted file or image, falling back to
/// `image.<ext>` (or `attachment` for non-images) when the source gives none.
String pastedFileName({String? name, String? uri, String? mimeType}) {
  final String? mime = normalizeMimeType(mimeType);
  final String? clean = _cleanName(name);
  if (clean != null) {
    if (_hasExtension.hasMatch(clean) ||
        mime == null ||
        !mime.startsWith("image/")) {
      return clean;
    }
    return "$clean.${extensionForImageMime(mime)}";
  }
  if (uri != null && uri.isNotEmpty) {
    final String? segment = _cleanName(
      Uri.tryParse(uri)?.pathSegments.lastOrNull,
    );
    if (segment != null && _hasExtension.hasMatch(segment)) return segment;
  }
  if (mime != null && mime.startsWith("image/")) {
    return "image.${extensionForImageMime(mime)}";
  }
  return "attachment";
}

/// Converts pasted image bytes into an [XFile] ready to stage in the composer,
/// or `null` when [bytes] are missing/empty or [mimeType] is unsupported.
XFile? xFileFromPastedImage({
  required Uint8List? bytes,
  required String? mimeType,
  String? name,
  String? uri,
}) {
  if (bytes == null || bytes.isEmpty) return null;
  final String? mime = resolvePastedImageMime(mimeType, bytes);
  if (mime == null) return null;
  final String fileName = pastedFileName(name: name, uri: uri, mimeType: mime);
  // IO derives XFile.name from path; web uses name. Always read via XFile.
  return XFile.fromData(bytes, name: fileName, path: fileName, mimeType: mime);
}

/// Converts Android keyboard rich content into a stageable [XFile], or `null`
/// for unsupported MIME types or empty data.
XFile? xFileFromInsertedContent(KeyboardInsertedContent content) =>
    xFileFromPastedImage(
      bytes: content.data,
      mimeType: content.mimeType,
      uri: content.uri,
    );

/// Selects files from a web `DataTransfer`'s `items` and `files` lists without
/// duplicating entries: prefers `items` when it yields files (catching pastes
/// where `clipboardData.files` is empty), falling back to `files`.
List<T> selectTransferFiles<T>({
  required Iterable<T> items,
  required Iterable<T> files,
  required int Function(T) sizeOf,
  required bool skipEmpty,
}) {
  List<T> keep(Iterable<T> source) => [
    for (final file in source)
      if (!skipEmpty || sizeOf(file) > 0) file,
  ];
  final List<T> fromItems = keep(items);
  if (fromItems.isNotEmpty) return fromItems;
  return keep(files);
}
