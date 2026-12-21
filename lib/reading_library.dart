import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:charset/charset.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'app_language.dart';

enum ReadingKind { novel, comic }

enum ReadingOrigin { local, module }

const readingImageExtensions = {
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
  '.bmp',
  '.avif',
};

class ReadingChapter {
  const ReadingChapter({
    required this.id,
    required this.title,
    this.text = '',
    this.pages = const [],
  });

  final String id;
  final String title;
  final String text;
  final List<String> pages;
}

class ReadingBook {
  ReadingBook({
    required this.id,
    required this.title,
    required this.kind,
    required this.origin,
    this.author = '',
    this.intro = '',
    this.cover = '',
    this.format = '',
    this.localPath = '',
    this.moduleId = '',
    this.moduleName = '',
    this.remoteId = '',
    this.chapterCount = 0,
    this.progressChapter = 0,
    this.progressPage = 0,
    this.progressOffset = 0,
    DateTime? addedAt,
    DateTime? updatedAt,
  }) : addedAt = addedAt ?? DateTime.now(),
       updatedAt = updatedAt ?? DateTime.now();

  factory ReadingBook.fromJson(Map<String, dynamic> json) => ReadingBook(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    kind: json['kind'] == 'comic' ? ReadingKind.comic : ReadingKind.novel,
    origin: json['origin'] == 'module'
        ? ReadingOrigin.module
        : ReadingOrigin.local,
    author: json['author'] as String? ?? '',
    intro: json['intro'] as String? ?? '',
    cover: json['cover'] as String? ?? '',
    format: json['format'] as String? ?? '',
    localPath: json['localPath'] as String? ?? '',
    moduleId: json['moduleId'] as String? ?? '',
    moduleName: json['moduleName'] as String? ?? '',
    remoteId: json['remoteId'] as String? ?? '',
    chapterCount: json['chapterCount'] as int? ?? 0,
    progressChapter: json['progressChapter'] as int? ?? 0,
    progressPage: json['progressPage'] as int? ?? 0,
    progressOffset: (json['progressOffset'] as num? ?? 0).toDouble(),
    addedAt: DateTime.tryParse(json['addedAt'] as String? ?? ''),
    updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
  );

  final String id;
  String title;
  final ReadingKind kind;
  final ReadingOrigin origin;
  String author;
  String intro;
  String cover;
  final String format;
  final String localPath;
  final String moduleId;
  final String moduleName;
  final String remoteId;
  int chapterCount;
  int progressChapter;
  int progressPage;
  double progressOffset;
  final DateTime addedAt;
  DateTime updatedAt;

  bool get started =>
      progressChapter > 0 || progressPage > 0 || progressOffset > 0;

  String get progressLabel {
    if (!started) return tr('未开始');
    if (kind == ReadingKind.comic) {
      return tr('读到第 {0} 话 · 第 {1} 页', [progressChapter + 1, progressPage + 1]);
    }
    return chapterCount > 0
        ? tr('读到第 {0} / {1} 章', [progressChapter + 1, chapterCount])
        : tr('读到第 {0} 章', [progressChapter + 1]);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'origin': origin.name,
    'author': author,
    'intro': intro,
    'cover': cover,
    'format': format,
    'localPath': localPath,
    'moduleId': moduleId,
    'moduleName': moduleName,
    'remoteId': remoteId,
    'chapterCount': chapterCount,
    'progressChapter': progressChapter,
    'progressPage': progressPage,
    'progressOffset': progressOffset,
    'addedAt': addedAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };
}

class ReadingSettings {
  const ReadingSettings({
    this.fontSize = 18,
    this.lineHeight = 1.7,
    this.paper = 0,
    this.comicScroll = false,
  });

  factory ReadingSettings.fromJson(Map<String, dynamic> json) =>
      ReadingSettings(
        fontSize: (json['fontSize'] as num? ?? 18)
            .toDouble()
            .clamp(13, 30)
            .toDouble(),
        lineHeight: (json['lineHeight'] as num? ?? 1.7)
            .toDouble()
            .clamp(1.3, 2.4)
            .toDouble(),
        paper: (json['paper'] as int? ?? 0).clamp(0, 2),
        comicScroll: json['comicScroll'] == true,
      );

  final double fontSize;
  final double lineHeight;
  final int paper;
  final bool comicScroll;

  ReadingSettings copyWith({
    double? fontSize,
    double? lineHeight,
    int? paper,
    bool? comicScroll,
  }) => ReadingSettings(
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    paper: paper ?? this.paper,
    comicScroll: comicScroll ?? this.comicScroll,
  );

  Map<String, Object?> toJson() => {
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'paper': paper,
    'comicScroll': comicScroll,
  };
}

class ReadingFailure implements Exception {
  const ReadingFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

String decodeReadingText(List<int> bytes) {
  var data = bytes;
  if (data.length >= 3 &&
      data[0] == 0xEF &&
      data[1] == 0xBB &&
      data[2] == 0xBF) {
    data = data.sublist(3);
  } else if (data.length >= 2 &&
      ((data[0] == 0xFF && data[1] == 0xFE) ||
          (data[0] == 0xFE && data[1] == 0xFF))) {
    return utf16.decode(data);
  }
  try {
    return utf8.decode(data);
  } on FormatException {
    try {
      return gbk.decode(data);
    } catch (_) {
      return utf8.decode(data, allowMalformed: true);
    }
  }
}

final _chapterHeading = RegExp(
  r'^\s*(第\s*[0-9零一二三四五六七八九十百千两]+\s*[章节回卷部篇集话][^\n]{0,60}|Chapter\s+\d+[^\n]{0,60}|序章|楔子|引子|尾声|后记|番外[^\n]{0,40})\s*$',
  multiLine: true,
);

List<ReadingChapter> splitNovelChapters(String raw) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (text.isEmpty) return const [];
  final matches = _chapterHeading.allMatches(text).toList();
  final chapters = <ReadingChapter>[];
  if (matches.length >= 2) {
    final head = text.substring(0, matches.first.start).trim();
    if (head.length > 200) {
      chapters.add(ReadingChapter(id: '0', title: tr('前言'), text: head));
    }
    for (var i = 0; i < matches.length; i++) {
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      final body = text.substring(start, end).trim();
      chapters.add(
        ReadingChapter(
          id: '${chapters.length}',
          title: matches[i].group(0)!.trim(),
          text: body.isEmpty ? tr('（本章暂无内容）') : body,
        ),
      );
    }
    return chapters;
  }
  const chunk = 9000;
  var index = 0;
  var part = 1;
  while (index < text.length) {
    var end = (index + chunk).clamp(0, text.length);
    if (end < text.length) {
      final newline = text.lastIndexOf('\n', end);
      if (newline > index + chunk ~/ 2) end = newline;
    }
    chapters.add(
      ReadingChapter(
        id: '${part - 1}',
        title: tr('第 {0} 部分', [part]),
        text: text.substring(index, end).trim(),
      ),
    );
    index = end;
    part++;
  }
  return chapters;
}

String htmlToReadingText(String html) {
  var text = html
      .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</(p|div|h[1-6]|li|section|article)>', caseSensitive: false),
        '\n\n',
      )
      .replaceAll(RegExp(r'<[^>]+>'), '');
  const entities = {
    '&nbsp;': ' ',
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&apos;': "'",
    '&mdash;': '—',
    '&hellip;': '…',
  };
  entities.forEach((key, value) => text = text.replaceAll(key, value));
  text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
    final code = int.tryParse(match.group(1)!);
    return code == null ? '' : String.fromCharCode(code);
  });
  return text
      .split('\n')
      .map((line) => line.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

int naturalCompare(String a, String b) {
  final pattern = RegExp(r'\d+|\D+');
  final left = pattern
      .allMatches(a.toLowerCase())
      .map((m) => m.group(0)!)
      .toList();
  final right = pattern
      .allMatches(b.toLowerCase())
      .map((m) => m.group(0)!)
      .toList();
  for (var i = 0; i < left.length && i < right.length; i++) {
    final ln = int.tryParse(left[i]);
    final rn = int.tryParse(right[i]);
    final result = ln != null && rn != null
        ? ln.compareTo(rn)
        : left[i].compareTo(right[i]);
    if (result != 0) return result;
  }
  return left.length.compareTo(right.length);
}

bool isReadingImage(String name) =>
    readingImageExtensions.contains(path.extension(name).toLowerCase());

String safeArchiveName(String name) {
  final normalized = name.replaceAll(r'\', '/');
  final parts = normalized
      .split('/')
      .where((part) => part.isNotEmpty && part != '.' && part != '..')
      .toList();
  return parts.join('/');
}

class EpubContent {
  const EpubContent(this.title, this.author, this.chapters);
  final String title;
  final String author;
  final List<ReadingChapter> chapters;
}

EpubContent parseEpub(List<int> bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw ReadingFailure(tr('EPUB 文件无法解析'));
  }
  final files = <String, ArchiveFile>{};
  for (final file in archive) {
    if (file.isFile) files[safeArchiveName(file.name)] = file;
  }
  String? readText(String name) {
    final file = files[name];
    if (file == null) return null;
    return decodeReadingText(file.content);
  }

  var opfPath = '';
  final container = readText('META-INF/container.xml') ?? '';
  final rootFile = RegExp(r'full-path="([^"]+)"').firstMatch(container);
  if (rootFile != null) opfPath = safeArchiveName(rootFile.group(1)!);
  if (opfPath.isEmpty) {
    opfPath = files.keys.firstWhere(
      (name) => name.toLowerCase().endsWith('.opf'),
      orElse: () => '',
    );
  }
  final opf = opfPath.isEmpty ? '' : readText(opfPath) ?? '';
  String meta(String tag) {
    final match = RegExp(
      '<(?:[\\w-]+:)?$tag[^>]*>([\\s\\S]*?)</(?:[\\w-]+:)?$tag>',
      caseSensitive: false,
    ).firstMatch(opf);
    return match == null ? '' : htmlToReadingText(match.group(1)!);
  }

  final manifest = <String, String>{};
  for (final match in RegExp(
    r'<item\b[^>]*>',
    caseSensitive: false,
  ).allMatches(opf)) {
    final tag = match.group(0)!;
    final id = RegExp(r'\bid="([^"]+)"').firstMatch(tag)?.group(1);
    final href = RegExp(r'\bhref="([^"]+)"').firstMatch(tag)?.group(1);
    if (id != null && href != null) manifest[id] = href;
  }
  final spine = [
    for (final match in RegExp(
      r'<itemref\b[^>]*>',
      caseSensitive: false,
    ).allMatches(opf))
      if (RegExp(r'\bidref="([^"]+)"').firstMatch(match.group(0)!)
          case final id?)
        id.group(1)!,
  ];
  final base = path.posix.dirname(opfPath);
  final chapters = <ReadingChapter>[];
  final ordered = spine.isEmpty
      ? files.keys
            .where(
              (name) =>
                  name.toLowerCase().endsWith('.xhtml') ||
                  name.toLowerCase().endsWith('.html') ||
                  name.toLowerCase().endsWith('.htm'),
            )
            .toList()
      : [
          for (final id in spine)
            if (manifest[id] case final href?)
              safeArchiveName(
                path.posix.normalize(
                  path.posix.join(
                    base == '.' ? '' : base,
                    Uri.decodeComponent(href),
                  ),
                ),
              ),
        ];
  for (final name in ordered) {
    final html = readText(name);
    if (html == null) continue;
    final heading = RegExp(
      r'<h[1-3][^>]*>([\s\S]*?)</h[1-3]>',
      caseSensitive: false,
    ).firstMatch(html);
    final titleMatch = RegExp(
      r'<title[^>]*>([\s\S]*?)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    final text = htmlToReadingText(html);
    if (text.isEmpty) continue;
    var title = heading != null
        ? htmlToReadingText(heading.group(1)!)
        : titleMatch != null
        ? htmlToReadingText(titleMatch.group(1)!)
        : '';
    if (title.isEmpty) title = tr('第 {0} 章', [chapters.length + 1]);
    chapters.add(
      ReadingChapter(id: '${chapters.length}', title: title, text: text),
    );
  }
  if (chapters.isEmpty) throw ReadingFailure(tr('EPUB 里没有可读的章节'));
  return EpubContent(meta('title'), meta('creator'), chapters);
}

class ReadingLibrary extends ChangeNotifier {
  ReadingLibrary(this.root);

  static Future<ReadingLibrary> open() async {
    final support = await getApplicationSupportDirectory();
    final library = ReadingLibrary(
      Directory(path.join(support.path, 'reading')),
    );
    await library.load();
    return library;
  }

  final Directory root;
  final List<ReadingBook> books = [];
  ReadingSettings settings = const ReadingSettings();
  bool loaded = false;
  String loadError = '';

  Directory get booksRoot => Directory(path.join(root.path, 'books'));
  Directory get modulesRoot => Directory(path.join(root.path, 'modules'));
  File get _indexFile => File(path.join(root.path, 'library.json'));

  Future<void> load() async {
    try {
      await root.create(recursive: true);
      if (await _indexFile.exists()) {
        final decoded = jsonDecode(await _indexFile.readAsString());
        if (decoded is Map<String, dynamic>) {
          books
            ..clear()
            ..addAll(
              (decoded['books'] as List? ?? const [])
                  .whereType<Map<String, dynamic>>()
                  .map(ReadingBook.fromJson)
                  .where((book) => book.id.isNotEmpty),
            );
          final rawSettings = decoded['settings'];
          if (rawSettings is Map<String, dynamic>) {
            settings = ReadingSettings.fromJson(rawSettings);
          }
        }
      }
      _sort();
      loadError = '';
    } catch (error) {
      loadError = tr('书架数据读取失败：{0}', [error]);
    }
    loaded = true;
    notifyListeners();
  }

  void _sort() => books.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Future<void> _save() async {
    await root.create(recursive: true);
    final temp = File('${_indexFile.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'books': [for (final book in books) book.toJson()],
        'settings': settings.toJson(),
      }),
      flush: true,
    );
    if (await _indexFile.exists()) await _indexFile.delete();
    await temp.rename(_indexFile.path);
  }

  Future<void> updateSettings(ReadingSettings next) async {
    settings = next;
    notifyListeners();
    await _save();
  }

  ReadingBook? byId(String id) {
    for (final book in books) {
      if (book.id == id) return book;
    }
    return null;
  }

  Future<ReadingBook> addBook(ReadingBook book) async {
    final existing = byId(book.id);
    if (existing != null) return existing;
    books.add(book);
    _sort();
    notifyListeners();
    await _save();
    return book;
  }

  Future<void> removeBook(ReadingBook book) async {
    books.removeWhere((entry) => entry.id == book.id);
    notifyListeners();
    await _save();
    if (book.origin == ReadingOrigin.local) {
      final directory = Directory(path.join(booksRoot.path, book.id));
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  }

  Future<void> saveProgress(
    ReadingBook book, {
    int? chapter,
    int? page,
    double? offset,
    int? chapterCount,
  }) async {
    if (chapter != null) book.progressChapter = chapter;
    if (page != null) book.progressPage = page;
    if (offset != null) book.progressOffset = offset.clamp(0, 1).toDouble();
    if (chapterCount != null && chapterCount > 0) {
      book.chapterCount = chapterCount;
    }
    book.updatedAt = DateTime.now();
    _sort();
    notifyListeners();
    await _save();
  }

  String _newId(String seed) {
    final digest = sha256.convert(utf8.encode(seed)).toString();
    return digest.substring(0, 20);
  }

  Future<ReadingBook> importFile({
    required String name,
    required List<int> bytes,
  }) async {
    final extension = path.extension(name).toLowerCase();
    final title = path.basenameWithoutExtension(name).trim();
    if (bytes.isEmpty) throw ReadingFailure(tr('文件是空的'));
    switch (extension) {
      case '.txt':
        final text = decodeReadingText(bytes);
        if (text.trim().isEmpty) throw ReadingFailure(tr('TXT 里没有文字'));
        return _storeLocal(
          name: name,
          bytes: bytes,
          title: title,
          kind: ReadingKind.novel,
          format: 'txt',
          chapterCount: splitNovelChapters(text).length,
        );
      case '.epub':
        final epub = parseEpub(bytes);
        return _storeLocal(
          name: name,
          bytes: bytes,
          title: epub.title.isEmpty ? title : epub.title,
          author: epub.author,
          kind: ReadingKind.novel,
          format: 'epub',
          chapterCount: epub.chapters.length,
        );
      case '.cbz':
      case '.zip':
        final pages = _comicEntries(bytes);
        if (pages.isEmpty) {
          throw ReadingFailure(tr('压缩包里没有漫画图片（jpg/png/webp 等）'));
        }
        final book = await _storeLocal(
          name: name,
          bytes: bytes,
          title: title,
          kind: ReadingKind.comic,
          format: extension.substring(1),
          chapterCount: _groupComicPages(pages.keys.toList()).length,
        );
        await _extractComic(book, bytes);
        return book;
      default:
        throw ReadingFailure(tr('不支持这个格式，请选择 TXT、EPUB、CBZ 或 ZIP'));
    }
  }

  Future<ReadingBook> _storeLocal({
    required String name,
    required List<int> bytes,
    required String title,
    required ReadingKind kind,
    required String format,
    required int chapterCount,
    String author = '',
  }) async {
    final id = _newId('${sha256.convert(bytes)}:$name');
    final existing = byId(id);
    if (existing != null) return existing;
    final directory = Directory(path.join(booksRoot.path, id));
    await directory.create(recursive: true);
    final fileName = 'source.$format';
    await File(
      path.join(directory.path, fileName),
    ).writeAsBytes(bytes, flush: true);
    final book = ReadingBook(
      id: id,
      title: title.isEmpty ? tr('未命名') : title,
      author: author,
      kind: kind,
      origin: ReadingOrigin.local,
      format: format,
      localPath: path.join('books', id, fileName),
      chapterCount: chapterCount,
    );
    return addBook(book);
  }

  Map<String, List<int>> _comicEntries(List<int> bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw ReadingFailure(tr('压缩包无法解析'));
    }
    final entries = <String, List<int>>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      final name = safeArchiveName(file.name);
      if (name.isEmpty ||
          name.startsWith('__MACOSX/') ||
          !isReadingImage(name)) {
        continue;
      }
      entries[name] = file.content;
    }
    return entries;
  }

  Map<String, List<String>> _groupComicPages(List<String> names) {
    final sorted = [...names]..sort(naturalCompare);
    final groups = <String, List<String>>{};
    for (final name in sorted) {
      final directory = path.posix.dirname(name);
      final key = directory == '.' ? '' : directory;
      groups.putIfAbsent(key, () => []).add(name);
    }
    if (groups.length == 1) return groups;
    final keys = groups.keys.toList()..sort(naturalCompare);
    return {for (final key in keys) key: groups[key]!};
  }

  Future<void> _extractComic(ReadingBook book, List<int> bytes) async {
    final entries = _comicEntries(bytes);
    final groups = _groupComicPages(entries.keys.toList());
    final directory = Directory(path.join(booksRoot.path, book.id, 'pages'));
    await directory.create(recursive: true);
    var chapterIndex = 0;
    for (final group in groups.values) {
      final chapterDirectory = Directory(
        path.join(directory.path, chapterIndex.toString().padLeft(4, '0')),
      );
      await chapterDirectory.create(recursive: true);
      for (var i = 0; i < group.length; i++) {
        final extension = path.extension(group[i]).toLowerCase();
        await File(
          path.join(
            chapterDirectory.path,
            '${i.toString().padLeft(5, '0')}$extension',
          ),
        ).writeAsBytes(entries[group[i]]!, flush: true);
      }
      chapterIndex++;
    }
  }

  Future<ReadingBook> importComicFolder(String folderPath) async {
    final source = Directory(folderPath);
    if (!await source.exists()) throw ReadingFailure(tr('文件夹不存在'));
    final images = <File>[];
    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File && isReadingImage(entity.path)) images.add(entity);
    }
    if (images.isEmpty) {
      throw ReadingFailure(tr('文件夹里没有漫画图片（jpg/png/webp 等）'));
    }
    images.sort(
      (a, b) => naturalCompare(
        path.relative(a.path, from: source.path),
        path.relative(b.path, from: source.path),
      ),
    );
    final seed = images
        .map(
          (file) =>
              '${path.relative(file.path, from: source.path)}:${file.lengthSync()}',
        )
        .join('|');
    final id = _newId('folder:$folderPath:$seed');
    final existing = byId(id);
    if (existing != null) return existing;
    final groups = <String, List<File>>{};
    for (final file in images) {
      final relative = path.relative(file.path, from: source.path);
      final directory = path.dirname(relative);
      groups.putIfAbsent(directory == '.' ? '' : directory, () => []).add(file);
    }
    final keys = groups.keys.toList()..sort(naturalCompare);
    final pagesRoot = Directory(path.join(booksRoot.path, id, 'pages'));
    await pagesRoot.create(recursive: true);
    for (var chapter = 0; chapter < keys.length; chapter++) {
      final chapterDirectory = Directory(
        path.join(pagesRoot.path, chapter.toString().padLeft(4, '0')),
      );
      await chapterDirectory.create(recursive: true);
      final files = groups[keys[chapter]]!;
      for (var i = 0; i < files.length; i++) {
        final extension = path.extension(files[i].path).toLowerCase();
        await files[i].copy(
          path.join(
            chapterDirectory.path,
            '${i.toString().padLeft(5, '0')}$extension',
          ),
        );
      }
    }
    final book = ReadingBook(
      id: id,
      title: path.basename(folderPath),
      kind: ReadingKind.comic,
      origin: ReadingOrigin.local,
      format: 'folder',
      localPath: path.join('books', id),
      chapterCount: keys.length,
    );
    return addBook(book);
  }

  Future<List<ReadingChapter>> localChapters(ReadingBook book) async {
    if (book.kind == ReadingKind.comic) {
      final pagesRoot = Directory(path.join(booksRoot.path, book.id, 'pages'));
      if (!await pagesRoot.exists()) {
        final source = File(path.join(root.path, book.localPath));
        if (!await source.exists()) {
          throw ReadingFailure(tr('本地文件已不存在，请重新导入'));
        }
        await _extractComic(book, await source.readAsBytes());
      }
      final chapterDirectories = <Directory>[];
      await for (final entity in pagesRoot.list()) {
        if (entity is Directory) chapterDirectories.add(entity);
      }
      chapterDirectories.sort((a, b) => naturalCompare(a.path, b.path));
      final chapters = <ReadingChapter>[];
      for (var i = 0; i < chapterDirectories.length; i++) {
        final pages = <String>[];
        await for (final entity in chapterDirectories[i].list()) {
          if (entity is File && isReadingImage(entity.path)) {
            pages.add(entity.path);
          }
        }
        pages.sort(naturalCompare);
        if (pages.isNotEmpty) {
          chapters.add(
            ReadingChapter(
              id: '$i',
              title: tr('第 {0} 话', [i + 1]),
              pages: pages,
            ),
          );
        }
      }
      if (chapters.isEmpty) throw ReadingFailure(tr('没有可读的漫画页'));
      return chapters;
    }
    final source = File(path.join(root.path, book.localPath));
    if (!await source.exists()) {
      throw ReadingFailure(tr('本地文件已不存在，请重新导入'));
    }
    final bytes = await source.readAsBytes();
    return switch (book.format) {
      'epub' => parseEpub(bytes).chapters,
      _ => splitNovelChapters(decodeReadingText(bytes)),
    };
  }
}
