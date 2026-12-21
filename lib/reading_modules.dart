import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import 'app_language.dart';
import 'reading_library.dart';

class ReadingModuleManifest {
  const ReadingModuleManifest({
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.type = 'both',
    this.adult = false,
    this.hosts = const [],
    this.capabilities = const [],
  });

  factory ReadingModuleManifest.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String? ?? '';
    final name = json['name'] as String? ?? '';
    if (!RegExp(r'^[a-z0-9_-]{1,32}$').hasMatch(id)) {
      throw ReadingFailure(tr('模块清单 id 不合法（小写字母、数字、_、-，最长 32 个字符）'));
    }
    if (name.trim().isEmpty) throw ReadingFailure(tr('模块清单缺少 name'));
    if (json['runtime'] != 'reading') {
      throw ReadingFailure(
        tr('这不是阅读模块（manifest 的 runtime 应为 "reading"），影视模块请到 我的 › 模块 安装'),
      );
    }
    if ((json['api'] as int? ?? 1) != 1) {
      throw ReadingFailure(tr('不支持的阅读模块 api 版本'));
    }
    final type = json['type'] as String? ?? 'both';
    if (!{'novel', 'comic', 'both'}.contains(type)) {
      throw ReadingFailure(tr('模块 type 应为 novel、comic 或 both'));
    }
    return ReadingModuleManifest(
      id: id,
      name: name,
      version: json['version'] as String? ?? '',
      description: json['description'] as String? ?? '',
      type: type,
      adult: json['adult'] == true,
      hosts: (json['hosts'] as List? ?? const []).whereType<String>().toList(),
      capabilities: (json['capabilities'] as List? ?? const [])
          .whereType<String>()
          .toList(),
    );
  }

  final String id;
  final String name;
  final String version;
  final String description;
  final String type;
  final bool adult;
  final List<String> hosts;
  final List<String> capabilities;

  String get typeLabel => switch (type) {
    'novel' => tr('小说'),
    'comic' => tr('漫画'),
    _ => tr('小说 + 漫画'),
  };

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'description': description,
    'runtime': 'reading',
    'api': 1,
    'type': type,
    'adult': adult,
    'hosts': hosts,
    'capabilities': capabilities,
  };
}

class ReadingSourceBook {
  const ReadingSourceBook({
    required this.moduleId,
    required this.moduleName,
    required this.remoteId,
    required this.title,
    required this.kind,
    this.author = '',
    this.intro = '',
    this.cover = '',
    this.chapterCount = 0,
  });

  final String moduleId;
  final String moduleName;
  final String remoteId;
  final String title;
  final ReadingKind kind;
  final String author;
  final String intro;
  final String cover;
  final int chapterCount;

  String get shelfId => 'module:$moduleId:$remoteId';

  ReadingBook toShelfBook() => ReadingBook(
    id: shelfId,
    title: title,
    author: author,
    intro: intro,
    cover: cover,
    kind: kind,
    origin: ReadingOrigin.module,
    moduleId: moduleId,
    moduleName: moduleName,
    remoteId: remoteId,
    chapterCount: chapterCount,
  );
}

abstract interface class ReadingSource {
  ReadingModuleManifest get manifest;
  Future<List<ReadingSourceBook>> catalog({String query = ''});
  Future<List<ReadingChapter>> chapters(String remoteId);
}

class InstalledReadingModule {
  const InstalledReadingModule({
    required this.manifest,
    required this.enabled,
    required this.bookCount,
  });

  final ReadingModuleManifest manifest;
  final bool enabled;
  final int bookCount;
}

class PreparedReadingModule {
  const PreparedReadingModule(this.manifest, this.bytes, this.bookCount);
  final ReadingModuleManifest manifest;
  final List<int> bytes;
  final int bookCount;
}

class _ModulePackage {
  const _ModulePackage(this.manifest, this.files, this.prefix);
  final ReadingModuleManifest manifest;
  final Map<String, List<int>> files;
  final String prefix;

  List<int>? file(String name) => files['$prefix$name'];
}

_ModulePackage _parsePackage(List<int> bytes) {
  if (bytes.length > 64 * 1024 * 1024) {
    throw ReadingFailure(tr('阅读模块包超过 64 MB'));
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw ReadingFailure(tr('模块包不是有效的 zip 文件'));
  }
  final files = <String, List<int>>{};
  var total = 0;
  for (final entry in archive) {
    if (!entry.isFile) continue;
    final name = safeArchiveName(entry.name);
    if (name.isEmpty || name.startsWith('__MACOSX/')) continue;
    final content = entry.content;
    total += content.length;
    if (total > 256 * 1024 * 1024) {
      throw ReadingFailure(tr('阅读模块解压后超过 256 MB'));
    }
    files[name] = content;
  }
  var prefix = '';
  if (!files.containsKey('manifest.json')) {
    final nested = files.keys
        .where((name) => name.endsWith('/manifest.json'))
        .toList();
    if (nested.length == 1) {
      prefix = nested.single.substring(
        0,
        nested.single.length - 'manifest.json'.length,
      );
    }
  }
  final manifestBytes = files['${prefix}manifest.json'];
  if (manifestBytes == null) {
    throw ReadingFailure(tr('模块包里没有 manifest.json'));
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(decodeReadingText(manifestBytes));
  } catch (_) {
    throw ReadingFailure(tr('manifest.json 不是有效的 JSON'));
  }
  if (decoded is! Map<String, dynamic>) {
    throw ReadingFailure(tr('manifest.json 格式不正确'));
  }
  final manifest = ReadingModuleManifest.fromJson(decoded);
  if (!files.containsKey('${prefix}catalog.json')) {
    throw ReadingFailure(tr('模块包里没有 catalog.json'));
  }
  return _ModulePackage(manifest, files, prefix);
}

List<Map<String, dynamic>> _catalogBooks(_ModulePackage package) {
  final bytes = package.file('catalog.json');
  if (bytes == null) throw ReadingFailure(tr('模块包里没有 catalog.json'));
  final Object? decoded;
  try {
    decoded = jsonDecode(decodeReadingText(bytes));
  } catch (_) {
    throw ReadingFailure(tr('catalog.json 不是有效的 JSON'));
  }
  final list = decoded is Map<String, dynamic>
      ? decoded['books']
      : decoded is List
      ? decoded
      : null;
  if (list is! List) throw ReadingFailure(tr('catalog.json 缺少 books 列表'));
  return list.whereType<Map<String, dynamic>>().toList();
}

class ReadingModules extends ChangeNotifier {
  ReadingModules(this.library);

  final ReadingLibrary library;
  final List<InstalledReadingModule> installed = [];
  bool loaded = false;

  Directory get _root => library.modulesRoot;
  File get _stateFile => File(path.join(_root.path, 'state.json'));

  Future<Set<String>> _disabled() async {
    try {
      if (!await _stateFile.exists()) return {};
      final decoded = jsonDecode(await _stateFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        return (decoded['disabled'] as List? ?? const [])
            .whereType<String>()
            .toSet();
      }
    } catch (_) {}
    return {};
  }

  Future<void> _saveDisabled(Set<String> disabled) async {
    await _root.create(recursive: true);
    await _stateFile.writeAsString(
      jsonEncode({'disabled': disabled.toList()..sort()}),
      flush: true,
    );
  }

  Future<void> load() async {
    installed.clear();
    try {
      await _root.create(recursive: true);
      final disabled = await _disabled();
      await for (final entity in _root.list()) {
        if (entity is! Directory) continue;
        final manifestFile = File(path.join(entity.path, 'manifest.json'));
        if (!await manifestFile.exists()) continue;
        try {
          final manifest = ReadingModuleManifest.fromJson(
            jsonDecode(await manifestFile.readAsString())
                as Map<String, dynamic>,
          );
          if (manifest.id != path.basename(entity.path)) continue;
          var count = 0;
          try {
            count = _catalogBooks(await _readInstalled(manifest.id)).length;
          } catch (_) {}
          installed.add(
            InstalledReadingModule(
              manifest: manifest,
              enabled: !disabled.contains(manifest.id),
              bookCount: count,
            ),
          );
        } catch (_) {}
      }
      installed.sort((a, b) => a.manifest.name.compareTo(b.manifest.name));
    } catch (_) {}
    loaded = true;
    notifyListeners();
  }

  Future<_ModulePackage> _readInstalled(String id) async {
    final directory = Directory(path.join(_root.path, id));
    if (!await directory.exists()) {
      throw ReadingFailure(tr('阅读模块「{0}」未安装或已被卸载', [id]));
    }
    final files = <String, List<int>>{};
    await for (final entity in directory.list(recursive: true)) {
      if (entity is File) {
        final name = path
            .relative(entity.path, from: directory.path)
            .replaceAll(r'\', '/');
        files[name] = await entity.readAsBytes();
      }
    }
    final manifestBytes = files['manifest.json'];
    if (manifestBytes == null) throw ReadingFailure(tr('阅读模块数据损坏'));
    final manifest = ReadingModuleManifest.fromJson(
      jsonDecode(decodeReadingText(manifestBytes)) as Map<String, dynamic>,
    );
    return _ModulePackage(manifest, files, '');
  }

  PreparedReadingModule prepare(List<int> bytes) {
    final package = _parsePackage(bytes);
    final books = _catalogBooks(package);
    return PreparedReadingModule(package.manifest, bytes, books.length);
  }

  Future<PreparedReadingModule> prepareFromUrl(String address) async {
    final uri = Uri.tryParse(address.trim());
    if (uri == null || !{'http', 'https'}.contains(uri.scheme)) {
      throw ReadingFailure(tr('请输入 http 或 https 开头的模块包地址'));
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(uri);
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ReadingFailure(tr('下载模块失败（HTTP {0}）', [response.statusCode]));
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 64 * 1024 * 1024) {
          throw ReadingFailure(tr('阅读模块包超过 64 MB'));
        }
      }
      return prepare(bytes);
    } on ReadingFailure {
      rethrow;
    } catch (error) {
      throw ReadingFailure(tr('下载模块失败：{0}', [error]));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> install(PreparedReadingModule prepared) async {
    final package = _parsePackage(prepared.bytes);
    final target = Directory(path.join(_root.path, package.manifest.id));
    final staging = Directory('${target.path}.new');
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    for (final entry in package.files.entries) {
      if (!entry.key.startsWith(package.prefix)) continue;
      final name = entry.key.substring(package.prefix.length);
      if (name.isEmpty) continue;
      final file = File(path.join(staging.path, name));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.value, flush: true);
    }
    if (await target.exists()) await target.delete(recursive: true);
    await staging.rename(target.path);
    final disabled = await _disabled()
      ..remove(package.manifest.id);
    await _saveDisabled(disabled);
    await load();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final disabled = await _disabled();
    if (enabled) {
      disabled.remove(id);
    } else {
      disabled.add(id);
    }
    await _saveDisabled(disabled);
    await load();
  }

  Future<void> uninstall(String id) async {
    final directory = Directory(path.join(_root.path, id));
    if (await directory.exists()) await directory.delete(recursive: true);
    final disabled = await _disabled()
      ..remove(id);
    await _saveDisabled(disabled);
    await load();
  }

  bool isEnabled(String id) =>
      installed.any((module) => module.manifest.id == id && module.enabled);

  String _resolveAsset(_ModulePackage package, String value) {
    if (value.isEmpty) return '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      final host = Uri.tryParse(value)?.host ?? '';
      final allowed = package.manifest.hosts.any(
        (pattern) =>
            pattern == host ||
            (pattern.startsWith('*.') && host.endsWith(pattern.substring(1))),
      );
      if (!allowed) {
        throw ReadingFailure(tr('模块试图访问未在 manifest hosts 中声明的域名：{0}', [host]));
      }
      return value;
    }
    final name = safeArchiveName(value);
    return path.join(_root.path, package.manifest.id, name);
  }

  ReadingSourceBook _sourceBook(
    _ModulePackage package,
    Map<String, dynamic> json,
  ) {
    final kind = json['kind'] == 'comic'
        ? ReadingKind.comic
        : ReadingKind.novel;
    return ReadingSourceBook(
      moduleId: package.manifest.id,
      moduleName: package.manifest.name,
      remoteId: '${json['id'] ?? ''}',
      title: json['title'] as String? ?? tr('未命名'),
      kind: kind,
      author: json['author'] as String? ?? '',
      intro: json['intro'] as String? ?? '',
      cover: _resolveAsset(package, json['cover'] as String? ?? ''),
      chapterCount: (json['chapters'] as List? ?? const []).length,
    );
  }

  Future<List<ReadingSourceBook>> catalog({
    String query = '',
    String moduleId = '',
  }) async {
    if (!loaded) await load();
    final keyword = query.trim().toLowerCase();
    final result = <ReadingSourceBook>[];
    for (final module in installed) {
      if (!module.enabled) continue;
      if (moduleId.isNotEmpty && module.manifest.id != moduleId) continue;
      final package = await _readInstalled(module.manifest.id);
      for (final json in _catalogBooks(package)) {
        final book = _sourceBook(package, json);
        if (book.remoteId.isEmpty) continue;
        if (keyword.isNotEmpty &&
            !'${book.title} ${book.author}'.toLowerCase().contains(keyword)) {
          continue;
        }
        result.add(book);
      }
    }
    return result;
  }

  Future<List<ReadingChapter>> chapters(ReadingBook book) async {
    final package = await _readInstalled(book.moduleId);
    Map<String, dynamic>? found;
    for (final json in _catalogBooks(package)) {
      if ('${json['id'] ?? ''}' == book.remoteId) found = json;
    }
    if (found == null) {
      throw ReadingFailure(tr('模块里已经没有这本书了'));
    }
    final rawChapters = (found['chapters'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final chapters = <ReadingChapter>[];
    for (var i = 0; i < rawChapters.length; i++) {
      final json = rawChapters[i];
      var text = json['text'] as String? ?? '';
      final textFile = json['textFile'] as String? ?? '';
      if (text.isEmpty && textFile.isNotEmpty) {
        final bytes = package.file(safeArchiveName(textFile));
        if (bytes != null) text = decodeReadingText(bytes);
      }
      final textUrl = json['textUrl'] as String? ?? '';
      if (text.isEmpty && textUrl.isNotEmpty) {
        text = await _fetchText(_resolveAsset(package, textUrl));
      }
      final pages = [
        for (final page
            in (json['pages'] as List? ?? const []).whereType<String>())
          _resolveAsset(package, page),
      ];
      chapters.add(
        ReadingChapter(
          id: '${json['id'] ?? i}',
          title: json['title'] as String? ?? tr('第 {0} 章', [i + 1]),
          text: text.trim(),
          pages: pages,
        ),
      );
    }
    if (chapters.isEmpty) throw ReadingFailure(tr('这本书还没有章节'));
    return chapters;
  }

  Future<String> _fetchText(String address) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(Uri.parse(address));
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ReadingFailure(tr('正文加载失败（HTTP {0}）', [response.statusCode]));
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 8 * 1024 * 1024) {
          throw ReadingFailure(tr('正文文件过大'));
        }
      }
      final raw = decodeReadingText(bytes);
      return raw.contains('<html') || raw.contains('<p>')
          ? htmlToReadingText(raw)
          : raw.trim();
    } on ReadingFailure {
      rethrow;
    } catch (error) {
      throw ReadingFailure(tr('正文加载失败：{0}', [error]));
    } finally {
      client.close(force: true);
    }
  }
}
