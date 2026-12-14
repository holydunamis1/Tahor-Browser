/// Making a file name safe to save, and different from the ones in use.
library;

/// The name used when nothing better can be made.
const String fallbackFileName = 'download';

/// Longest name kept, extension included, in UTF-16 units.
const int maxFileNameLength = 120;

const int _maxExtensionLength = 16;

/// Names the system reserves; saving one of these breaks on some file systems.
final RegExp _reservedName = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$',
  caseSensitive: false,
);

/// Control characters, and the ones that reorder text so that `fdp.exe` can
/// be shown as `exe.pdf`.
final RegExp _invisible = RegExp(
  '[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2066-\u2069\ufeff]',
);

final RegExp _unsafe = RegExp(r'[<>:"|?*]');

/// The file extensions of the types a download usually is.
const Map<String, String> _extensionByMime = <String, String>{
  'application/pdf': 'pdf',
  'application/zip': 'zip',
  'application/x-zip-compressed': 'zip',
  'application/gzip': 'gz',
  'application/x-tar': 'tar',
  'application/vnd.android.package-archive': 'apk',
  'application/json': 'json',
  'application/msword': 'doc',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
      'docx',
  'application/vnd.ms-excel': 'xls',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'xlsx',
  'application/vnd.ms-powerpoint': 'ppt',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation':
      'pptx',
  'text/plain': 'txt',
  'text/html': 'html',
  'text/csv': 'csv',
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/gif': 'gif',
  'image/webp': 'webp',
  'image/svg+xml': 'svg',
  'audio/mpeg': 'mp3',
  'audio/ogg': 'ogg',
  'audio/wav': 'wav',
  'video/mp4': 'mp4',
  'video/webm': 'webm',
};

/// Whether [value] looks like `type/subtype`, short, with nothing odd in it.
/// A page supplies the types of the files it offers, so this is checked
/// before the type is stored or passed on.
bool isPlausibleMimeType(String? value) =>
    value != null &&
    value.length <= 100 &&
    RegExp(
      r"^[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]*/[A-Za-z0-9][A-Za-z0-9!#$&^_.+-]*$",
    ).hasMatch(value);

/// [mimeType] without its parameters and in lower case, or null when it is
/// not a plausible type.
String? normalizeMimeType(String? mimeType) {
  if (mimeType == null) {
    return null;
  }
  final String base = mimeType.split(';').first.trim().toLowerCase();
  return isPlausibleMimeType(base) ? base : null;
}

/// A safe file name made from [raw]: one path segment, no control or
/// direction-changing characters, none of the characters some systems refuse,
/// no leading or trailing dots, no reserved name, and not too long. The
/// extension is kept when the name is cut.
String sanitizeFileName(String raw, {String fallback = fallbackFileName}) {
  String name = raw.split(RegExp(r'[/\\]')).last;
  name = name
      .replaceAll(_invisible, '')
      .replaceAll(_unsafe, '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  name = name
      .replaceAll(RegExp(r'^[.\s]+'), '')
      .replaceAll(RegExp(r'[.\s]+$'), '');
  if (name.isEmpty || name.replaceAll('_', '').isEmpty) {
    name = fallback;
  }
  if (_reservedName.hasMatch(name)) {
    name = '_$name';
  }
  return _shorten(name, maxFileNameLength);
}

String _shorten(String name, int limit) {
  if (name.length <= limit) {
    return name;
  }
  final int dot = name.lastIndexOf('.');
  final bool hasExtension =
      dot > 0 && name.length - dot - 1 <= _maxExtensionLength;
  final String extension = hasExtension ? name.substring(dot) : '';
  final String stem = hasExtension ? name.substring(0, dot) : name;
  String cut = stem.substring(0, limit - extension.length);
  // Do not cut a character in two.
  if (cut.isNotEmpty && _isHighSurrogate(cut.codeUnitAt(cut.length - 1))) {
    cut = cut.substring(0, cut.length - 1);
  }
  return '${cut.trimRight()}$extension';
}

bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

/// The name for a download: the one the server or page suggested, else the
/// last part of the address, else [fallbackFileName]; given an extension from
/// [mimeType] when it has none.
String fileNameFor({required Uri url, String? suggested, String? mimeType}) {
  String? raw = suggested != null && suggested.trim().isNotEmpty
      ? suggested
      : null;
  if (raw == null && (url.isScheme('http') || url.isScheme('https'))) {
    final List<String> segments = url.pathSegments
        .where((String s) => s.isNotEmpty)
        .toList();
    if (segments.isNotEmpty) {
      try {
        raw = Uri.decodeComponent(segments.last);
      } on ArgumentError {
        raw = segments.last;
      }
    }
  }
  String name = sanitizeFileName(raw ?? fallbackFileName);
  final String? extension = _extensionByMime[normalizeMimeType(mimeType)];
  if (extension != null && !_hasExtension(name)) {
    name = _shorten('$name.$extension', maxFileNameLength);
  }
  return name;
}

bool _hasExtension(String name) {
  final int dot = name.lastIndexOf('.');
  return dot > 0 &&
      dot < name.length - 1 &&
      name.length - dot - 1 <= _maxExtensionLength;
}

/// [name], or `name (1).ext`, `name (2).ext` and so on, the first that is not
/// in [taken]. Names are compared without regard to case, as most file
/// systems do.
String uniqueFileName(String name, Iterable<String> taken) {
  final Set<String> used = <String>{
    for (final String t in taken) t.toLowerCase(),
  };
  if (!used.contains(name.toLowerCase())) {
    return name;
  }
  final int dot = name.lastIndexOf('.');
  final bool hasExtension =
      dot > 0 && name.length - dot - 1 <= _maxExtensionLength;
  final String stem = hasExtension ? name.substring(0, dot) : name;
  final String extension = hasExtension ? name.substring(dot) : '';
  for (int n = 1; ; n++) {
    final String suffix = ' ($n)$extension';
    final String candidate =
        '${_shorten(stem, maxFileNameLength - suffix.length)}$suffix';
    if (!used.contains(candidate.toLowerCase())) {
      return candidate;
    }
  }
}

/// The key a file is kept under in the app's own storage: the download's id,
/// then the name in letters, digits, dot, dash and underscore only, so a name
/// in any script is a valid key.
String storageKeyFor(String id, String fileName) {
  final String safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  final String key = '$id-$safe';
  if (key.length <= 128) {
    return key;
  }
  final int dot = safe.lastIndexOf('.');
  final String extension = dot > 0 && safe.length - dot <= _maxExtensionLength
      ? safe.substring(dot)
      : '';
  final String stem = dot > 0 && extension.isNotEmpty
      ? safe.substring(0, dot)
      : safe;
  return '$id-${stem.substring(0, 128 - id.length - 1 - extension.length)}$extension';
}

/// Whether [url] or [mimeType] is a streaming manifest (HLS, DASH or Smooth
/// Streaming), which is a list of pieces rather than a file.
bool isStreamingManifest(Uri url, String? mimeType) {
  final String path = url.path.toLowerCase();
  if (path.endsWith('.m3u8') ||
      path.endsWith('.m3u') ||
      path.endsWith('.mpd') ||
      path.endsWith('.ism') ||
      path.endsWith('.ismc')) {
    return true;
  }
  final String type = normalizeMimeType(mimeType) ?? '';
  return type.contains('mpegurl') ||
      type == 'application/dash+xml' ||
      type == 'application/vnd.ms-sstr+xml';
}
