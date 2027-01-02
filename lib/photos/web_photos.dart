import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Why photos could not be found or fetched, for the user to read.
class PhotoException implements Exception {
  const PhotoException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A photo that was found on the internet.
class FoundPhoto {
  const FoundPhoto({
    required this.title,
    required this.file,
    required this.small,
    required this.page,
    this.width = 0,
    this.height = 0,
    this.author,
    this.licence,
    this.copy,
    this.reusable = false,
  });
  final String title;

  /// The photo itself, and a small copy for lists.
  final Uri file;
  final Uri small;

  /// A smaller copy, in Full HD if possible, for when the photo itself is not given out.
  final Uri? copy;

  /// The web page that shows it.
  final Uri page;

  /// 0 if unknown.
  final int width;
  final int height;

  /// Whether the search says that it has a free licence.
  final bool reusable;

  /// Known only for photos of Wikimedia Commons.
  final String? author;
  final String? licence;

  FoundPhoto withSmall(Uri small) => FoundPhoto(
    title: title,
    file: file,
    small: small,
    page: page,
    width: width,
    height: height,
    author: author,
    licence: licence,
    copy: copy,
    reusable: reusable,
  );

  String get site => page.host.replaceFirst(RegExp(r'^www\.'), '');

  /// Who to name when the photo is used.
  String get credit => [?author, ?licence].join(', ');
}

enum PhotoShape {
  any('Any shape', null),
  tall('Tall', 'tall'),
  wide('Wide', 'wide'),
  square('Square', 'square');

  const PhotoShape(this.label, this.bing);
  final String label;
  final String? bing;

  /// Searches do not keep strictly to the wanted shape.
  bool fits(int width, int height) {
    if (this == any || width <= 0 || height <= 0) return true;
    final ratio = width / height;
    return switch (this) {
      tall => ratio < 0.9,
      wide => ratio > 1.1,
      _ => ratio >= 0.9 && ratio <= 1.1,
    };
  }
}

class PhotoFilter {
  const PhotoFilter({
    this.reusable = false,
    this.large = false,
    this.cutOut = false,
    this.shape = PhotoShape.any,
  });

  /// Only photos that may be changed and used for business, as far as Bing
  /// knows.
  final bool reusable;

  /// At least [largeSide] on the long side.
  final bool large;

  /// Pictures with a transparent background.
  final bool cutOut;
  final PhotoShape shape;

  static const largeSide = 1920;

  PhotoFilter copyWith({
    bool? reusable,
    bool? large,
    bool? cutOut,
    PhotoShape? shape,
  }) => PhotoFilter(
    reusable: reusable ?? this.reusable,
    large: large ?? this.large,
    cutOut: cutOut ?? this.cutOut,
    shape: shape ?? this.shape,
  );

  bool accepts(FoundPhoto p) =>
      (!large || max(p.width, p.height) >= largeSide) &&
      shape.fits(p.width, p.height);
}

/// What one request brought, and where the next one goes on, if it does.
typedef PhotoBatch = ({List<FoundPhoto> photos, int? next});

/// Finds photos on the internet and copies them to the phone.
abstract interface class PhotoSource {
  Future<PhotoBatch> search(String words, PhotoFilter filter, int from);

  /// Returns a temporary file. [onProgress] is told how much has arrived,
  /// 0 to 1, if the site says how large the photo is.
  Future<String> fetch(FoundPhoto photo, void Function(double) onProgress);

  /// The small copy, to show it to an AI.
  Future<Uint8List> small(FoundPhoto photo);

  /// Stops everything and deletes the files that were not added.
  Future<void> close();
}

/// Bing's pictures. Wikimedia Commons tells the maker and the licence of those
/// that are free to reuse, most of which come from there. Its own search is
/// too often busy.
/// The phone asks them directly, without a key or a server in between.
class WebPhotos implements PhotoSource {
  WebPhotos(this.folder, {HttpClient? client})
    : _client = client ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 12);
  }

  /// Where fetched photos wait until they are added.
  final Future<Directory> Function() folder;
  final HttpClient _client;
  var _files = 0;

  /// Bing answers programs that do not look like a browser with other pages.
  static const _browser =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// Wikimedia wants programs to say that they are one.
  static const _program = 'VideoEditor/1.0 (Android; photo search)';

  static bool _wikimedia(Uri address) =>
      address.host.endsWith('wikimedia.org') ||
      address.host.endsWith('wikipedia.org');

  /// What to send along when a picture is asked for.
  static Map<String, String> headersFor(Uri address) => {
    'User-Agent': _wikimedia(address) ? _program : _browser,
  };

  static const _wait = Duration(seconds: 25);
  static const _mostBytes = 60 * 1000 * 1000;

  Future<T> _guard<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on TimeoutException {
      throw const PhotoException('The site does not answer');
    } on SocketException {
      throw const PhotoException('No connection to the site');
    } on TlsException {
      throw const PhotoException('No secure connection to the site');
    } on HttpException {
      throw const PhotoException('The connection was lost');
    }
  }

  Future<HttpClientResponse> _open(
    Uri address, [
    Map<String, String> more = const {},
  ]) async {
    final request = await _client.getUrl(address).timeout(_wait);
    final headers = {
      ...headersFor(address),
      'Accept-Language': 'en-US,en;q=0.9',
      ...more,
    };
    headers.forEach(request.headers.set);
    return request.close().timeout(_wait);
  }

  Future<String> _read(Uri address) => _guard(() async {
    final reply = await _open(address);
    final text = await reply
        .timeout(_wait)
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    if (reply.statusCode == HttpStatus.ok) return text;
    throw PhotoException(
      reply.statusCode == HttpStatus.tooManyRequests
          ? 'Too many searches at once. Try again in a minute'
          : 'The search failed (${reply.statusCode})',
    );
  });

  @override
  Future<PhotoBatch> search(String words, PhotoFilter filter, int from) async {
    final batch = readBing(
      await _read(bingAddress(words, filter, from)),
      from,
      reusable: filter.reusable,
    );
    // The small pictures stay those of Bing: Wikimedia refuses whoever asks for
    // many at once.
    final names = {
      if (filter.reusable)
        for (final p in batch.photos) ?commonsName(p.file),
    };
    if (names.isEmpty) return batch;
    try {
      final facts = readCommons(await _read(commonsAddress(names)));
      return (
        photos: [
          for (final p in batch.photos)
            facts[commonsName(p.file)]?.withSmall(p.small) ?? p,
        ],
        next: batch.next,
      );
    } on PhotoException {
      return batch; // They can be used, only the maker is not known.
    } on FormatException {
      return batch;
    }
  }

  @override
  Future<String> fetch(
    FoundPhoto photo,
    void Function(double) onProgress,
  ) async {
    try {
      return await _fetch(photo.file, photo.page, onProgress);
    } on PhotoException {
      final copy = photo.copy;
      if (copy == null) rethrow;
      return _fetch(copy, photo.page, onProgress);
    }
  }

  Future<String> _fetch(Uri from, Uri page, void Function(double) onProgress) =>
      _guard(() async {
        // Some sites only give a photo to visitors of their own page.
        final reply = await _open(from, {
          if (!_wikimedia(from)) 'Referer': '$page',
        });
        final type = reply.headers.contentType;
        if (reply.statusCode == HttpStatus.tooManyRequests) {
          unawaited(reply.listen(null).cancel());
          throw const PhotoException(
            'The site wants a pause. Try again in some minutes',
          );
        }
        if (reply.statusCode != HttpStatus.ok ||
            type != null && type.primaryType == 'text') {
          unawaited(reply.listen(null).cancel());
          throw const PhotoException('This site does not give out the photo');
        }
        const tooLarge = PhotoException('This photo is too large');
        final length = reply.contentLength;
        if (length > _mostBytes) {
          unawaited(reply.listen(null).cancel());
          throw tooLarge;
        }
        final to = await (await folder()).create(recursive: true);
        final file = File('${to.path}/${_files++}.${_ending(type)}');
        final out = file.openWrite();
        var had = 0;
        try {
          await for (final part in reply.timeout(_wait)) {
            had += part.length;
            if (had > _mostBytes) throw tooLarge;
            out.add(part);
            if (length > 0) onProgress(had / length);
          }
        } finally {
          await out.close();
        }
        return file.path;
      });

  @override
  Future<Uint8List> small(FoundPhoto photo) => _guard(() async {
    final reply = await _open(photo.small);
    if (reply.statusCode != HttpStatus.ok) {
      unawaited(reply.listen(null).cancel());
      throw const PhotoException('There is no small picture');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in reply.timeout(_wait)) {
      bytes.add(part);
      if (bytes.length > 1000000) {
        throw const PhotoException('The small picture is too large');
      }
    }
    return bytes.takeBytes();
  });

  /// The phone looks at the contents, so the ending only has to be plausible.
  static String _ending(ContentType? type) => switch (type?.subType) {
    'png' => 'png',
    'webp' => 'webp',
    'gif' => 'gif',
    'avif' => 'avif',
    'heic' || 'heif' => 'heic',
    _ => 'jpg',
  };

  @override
  Future<void> close() async {
    _client.close(force: true);
    try {
      await (await folder()).delete(recursive: true);
    } on FileSystemException {
      // There was nothing.
    }
  }

  // Bing

  static const _bingCount = 35;

  /// The address from which Bing's own page gets more pictures.
  static Uri bingAddress(String words, PhotoFilter filter, int from) {
    final filters = [
      // Together with a licence this leaves hardly any. [PhotoFilter.accepts]
      // looks at the size in any case.
      if (filter.large && !filter.reusable) 'filterui:imagesize-wallpaper',
      if (filter.shape.bing case final shape?) 'filterui:aspect-$shape',
      if (filter.cutOut) 'filterui:photo-transparent',
      if (filter.reusable) 'filterui:license-L2_L3',
    ];
    return Uri.https('www.bing.com', '/images/async', {
      'q': words,
      'first': '$from',
      'count': '$_bingCount',
      'relp': '$_bingCount',
      'datsrc': 'I',
      'layout': 'RowBased',
      'mmasync': '1',
      'adlt': 'strict',
      if (filters.isNotEmpty) 'qft': ' ${filters.join(' ')}',
    });
  }

  static final _meta = RegExp(r'\sm="([^"]*)"');
  static final _size = RegExp(r'exph=(\d+)&amp;expw=(\d+)');

  static PhotoBatch readBing(String html, int from, {bool reusable = false}) {
    final tiles = html.split('class="iusc"').skip(1).toList();
    final photos = <FoundPhoto>[];
    for (final tile in tiles) {
      final meta = _meta.firstMatch(tile)?[1];
      if (meta == null) continue;
      final Object? facts;
      try {
        facts = jsonDecode(plain(meta));
      } on FormatException {
        continue;
      }
      if (facts is! Map) continue;
      final file = _address(facts['murl']);
      final small = _address(facts['turl']);
      if (file == null || small == null) continue;
      final size = _size.firstMatch(tile);
      photos.add(
        FoundPhoto(
          title: _title(facts['t']),
          file: file,
          small: small,
          page: _address(facts['purl']) ?? file,
          width: int.parse(size?[2] ?? '0'),
          height: int.parse(size?[1] ?? '0'),
          reusable: reusable,
        ),
      );
    }
    return (photos: photos, next: tiles.isEmpty ? null : from + tiles.length);
  }

  // Wikimedia Commons

  static final _thumbWidth = RegExp(r'/\d+px-');

  static final _commonsFile = RegExp(
    r'/wikipedia/commons/(?:thumb/)?\w/\w\w/([^/?]+)',
  );

  /// The name on Commons of a file that is stored there.
  static String? commonsName(Uri file) {
    if (!_wikimedia(file)) return null;
    final name = _commonsFile.firstMatch('$file')?.group(1);
    try {
      return name == null
          ? null
          : Uri.decodeComponent(name).replaceAll('_', ' ');
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Asks for what is known about at most 50 files.
  static Uri commonsAddress(Iterable<String> names) =>
      Uri.https('commons.wikimedia.org', '/w/api.php', {
        'action': 'query',
        'titles': [for (final name in names) 'File:$name'].join('|'),
        'prop': 'imageinfo',
        'iiprop': 'url|size|extmetadata',
        'iiextmetadatafilter': 'Artist|LicenseShortName',
        'iiurlwidth': '480',
        'format': 'json',
        'formatversion': '2',
      });

  /// The photos by [commonsName].
  static Map<String, FoundPhoto> readCommons(String json) {
    final pages = switch (jsonDecode(json)) {
      {'query': {'pages': final List<Object?> pages}} => pages,
      _ => throw const FormatException(),
    };
    final photos = <String, FoundPhoto>{};
    for (final page in pages) {
      if (page case {
        'title': final String title,
        'imageinfo': [final Map info, ...],
      }) {
        final file = _address(info['url']);
        if (file == null) continue;
        String? fact(String name) => switch (info['extmetadata']) {
          final Map all => switch (all[name]) {
            {'value': final String value} => _line(
              plain(value.replaceAll(RegExp('<[^>]*>'), ' ')),
            ),
            _ => null,
          },
          _ => null,
        };
        final name = title.replaceFirst(RegExp('^File:'), '');
        final width = _number(info['width']);
        final small = _address(info['thumburl']) ?? file;
        // Commons makes copies in a few fixed widths, and gives them out much
        // more freely than the originals.
        Uri? copy(int wide) => width > wide && '$small'.contains(_thumbWidth)
            ? Uri.parse('$small'.replaceFirst(_thumbWidth, '/${wide}px-'))
            : null;
        photos[name] = FoundPhoto(
          title: _title(name.replaceFirst(RegExp(r'\.\w{3,4}$'), '')),
          file: copy(3840) ?? file,
          copy: copy(1920) ?? copy(1280) ?? copy(960) ?? copy(500),
          small: small,
          page: _address(info['descriptionurl']) ?? file,
          width: width,
          height: _number(info['height']),
          author: fact('Artist'),
          licence: fact('LicenseShortName'),
          reusable: true,
        );
      }
    }
    return photos;
  }

  static int _number(Object? value) => value is int ? value : 0;

  /// Only secure addresses, because nearly every site has one by now.
  static Uri? _address(Object? text) {
    if (text is! String) return null;
    final address = Uri.tryParse(plain(text));
    return address == null ||
            address.host.isEmpty ||
            !(address.isScheme('https') || address.isScheme('http'))
        ? null
        : address.isScheme('http') && !address.hasPort
        ? address.replace(scheme: 'https')
        : address.isScheme('https')
        ? address
        : null;
  }

  static String? _line(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.isEmpty
        ? null
        : line.length > 120
        ? '${line.substring(0, 119)}…'
        : line;
  }

  static String _title(Object? text) =>
      (text is String ? _line(plain(text)) : null) ?? 'Photo';

  static final _entity = RegExp(r'&(#x?[0-9a-fA-F]+|\w+);');
  static const _named = {
    'amp': '&',
    'quot': '"',
    'apos': "'",
    'lt': '<',
    'gt': '>',
    'nbsp': ' ',
  };

  /// Text of a web page without its codes for special characters.
  static String plain(String html) => html.replaceAllMapped(_entity, (m) {
    final name = m[1]!;
    if (!name.startsWith('#')) return _named[name] ?? m[0]!;
    final code = name.startsWith('#x')
        ? int.tryParse(name.substring(2), radix: 16)
        : int.tryParse(name.substring(1));
    return code == null || code > 0x10FFFF ? m[0]! : String.fromCharCode(code);
  });
}

/// One search whose results arrive in parts.
class PhotoSearch {
  PhotoSearch(this.source, this.words, this.filter);
  final PhotoSource source;
  final String words;
  final PhotoFilter filter;

  final photos = <FoundPhoto>[];
  final _seen = <Uri>{};
  int? _next = 0;

  bool get hasMore => _next != null;

  static const _enough = 18;
  static const _mostRequests = 4;

  /// Adds more to [photos]. Asks again if the filter leaves only a few.
  Future<void> more() async {
    final wanted = photos.length + _enough;
    for (var i = 0; i < _mostRequests && photos.length < wanted; i++) {
      final from = _next;
      if (from == null) return;
      final batch = await source.search(words, filter, from);
      // Searches start again from the front when they run out.
      final fresh = batch.photos.where((p) => _seen.add(p.file)).toList();
      photos.addAll(fresh.where(filter.accepts));
      _next = fresh.isEmpty ? null : batch.next;
    }
  }
}
