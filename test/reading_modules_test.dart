import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:duanju_app/reading_library.dart';
import 'package:duanju_app/reading_modules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

List<int> moduleZip({
  String runtime = 'reading',
  List<String> hosts = const [],
  bool nested = false,
}) {
  final prefix = nested ? 'example-reading/' : '';
  final archive = Archive()
    ..add(
      ArchiveFile.string(
        '${prefix}manifest.json',
        jsonEncode({
          'id': 'example-reading',
          'name': '示例阅读源',
          'version': '1.0.0',
          'description': '测试模块',
          'runtime': runtime,
          'api': 1,
          'type': 'both',
          'adult': false,
          'hosts': hosts,
          'capabilities': ['search'],
        }),
      ),
    )
    ..add(
      ArchiveFile.string(
        '${prefix}catalog.json',
        jsonEncode({
          'books': [
            {
              'id': 'novel-1',
              'title': '测试小说',
              'author': '作者甲',
              'kind': 'novel',
              'intro': '简介',
              'chapters': [
                {'id': '1', 'title': '第一章', 'textFile': 'chapters/1.txt'},
                {'id': '2', 'title': '第二章', 'text': '内嵌正文'},
              ],
            },
            {
              'id': 'comic-1',
              'title': '测试漫画',
              'author': '作者乙',
              'kind': 'comic',
              'chapters': [
                {
                  'id': '1',
                  'title': '第 1 话',
                  'pages': ['pages/1.png', 'pages/2.png'],
                },
              ],
            },
          ],
        }),
      ),
    )
    ..add(ArchiveFile.string('${prefix}chapters/1.txt', '第一章正文'))
    ..add(
      ArchiveFile.bytes(
        '${prefix}pages/1.png',
        Uint8List.fromList([137, 80, 78, 71]),
      ),
    )
    ..add(
      ArchiveFile.bytes(
        '${prefix}pages/2.png',
        Uint8List.fromList([137, 80, 78, 71]),
      ),
    );
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  late Directory root;
  late ReadingLibrary library;
  late ReadingModules modules;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('reading-module-test-');
    library = ReadingLibrary(Directory(path.join(root.path, 'reading')));
    await library.load();
    modules = ReadingModules(library);
    await modules.load();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('手动安装阅读模块后可浏览搜索并阅读小说漫画', () async {
    final prepared = modules.prepare(moduleZip());
    expect(prepared.manifest.name, '示例阅读源');
    expect(prepared.bookCount, 2);
    await modules.install(prepared);
    expect(modules.installed.single.enabled, isTrue);

    final all = await modules.catalog();
    expect(all.length, 2);
    final found = await modules.catalog(query: '作者甲');
    expect(found.single.title, '测试小说');

    final novel = await library.addBook(found.single.toShelfBook());
    final novelChapters = await modules.chapters(novel);
    expect(novelChapters.first.text, '第一章正文');
    expect(novelChapters.last.text, '内嵌正文');

    final comicSource = all.firstWhere(
      (book) => book.kind == ReadingKind.comic,
    );
    final comic = await library.addBook(comicSource.toShelfBook());
    final comicChapters = await modules.chapters(comic);
    expect(comicChapters.single.pages.length, 2);
    expect(await File(comicChapters.single.pages.first).exists(), isTrue);
  });

  test('嵌套一层文件夹的模块包可安装，停用后书源为空，卸载后打不开', () async {
    await modules.install(modules.prepare(moduleZip(nested: true)));
    expect((await modules.catalog()).length, 2);

    await modules.setEnabled('example-reading', false);
    expect(await modules.catalog(), isEmpty);
    await modules.setEnabled('example-reading', true);
    expect((await modules.catalog()).length, 2);

    final book = await library.addBook(
      (await modules.catalog()).first.toShelfBook(),
    );
    await modules.uninstall('example-reading');
    expect(modules.installed, isEmpty);
    await expectLater(modules.chapters(book), throwsA(isA<ReadingFailure>()));
    expect(library.books.single.id, book.id);
  });

  test('影视 JS 模块和坏包被拒绝并给出中文提示', () {
    expect(
      () => modules.prepare(moduleZip(runtime: 'js')),
      throwsA(isA<ReadingFailure>()),
    );
    expect(() => modules.prepare([1, 2, 3]), throwsA(isA<ReadingFailure>()));
  });

  test('未声明域名的内容地址被拒绝', () async {
    final archive = Archive()
      ..add(
        ArchiveFile.string(
          'manifest.json',
          jsonEncode({
            'id': 'remote-test',
            'name': '远程测试',
            'version': '1.0.0',
            'runtime': 'reading',
            'api': 1,
            'type': 'comic',
            'adult': false,
            'hosts': ['cdn.example.com'],
          }),
        ),
      )
      ..add(
        ArchiveFile.string(
          'catalog.json',
          jsonEncode({
            'books': [
              {
                'id': 'c1',
                'title': '远程漫画',
                'kind': 'comic',
                'cover': 'https://evil.example.net/cover.jpg',
                'chapters': [
                  {
                    'id': '1',
                    'title': '第 1 话',
                    'pages': ['https://cdn.example.com/1.jpg'],
                  },
                ],
              },
            ],
          }),
        ),
      );
    await modules.install(modules.prepare(ZipEncoder().encodeBytes(archive)));
    await expectLater(modules.catalog(), throwsA(isA<ReadingFailure>()));
  });

  test('仓库自带示例模块 zip 可安装并阅读', () async {
    final bytes = await File(
      'reading_module_example/example-reading.zip',
    ).readAsBytes();
    final prepared = modules.prepare(bytes);
    expect(prepared.manifest.id, 'example-reading');
    await modules.install(prepared);
    final books = await modules.catalog();
    expect(books.map((book) => book.title), contains('灯塔守夜人（示例）'));
    final novel = await library.addBook(
      books.firstWhere((book) => book.kind == ReadingKind.novel).toShelfBook(),
    );
    expect((await modules.chapters(novel)).length, 3);
    final comic = await library.addBook(
      books.firstWhere((book) => book.kind == ReadingKind.comic).toShelfBook(),
    );
    expect((await modules.chapters(comic)).single.pages.length, 3);
  });
}
