import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:charset/charset.dart';
import 'package:duanju_app/reading_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;

List<int> zipOf(Map<String, Object> entries) {
  final archive = Archive();
  entries.forEach((name, content) {
    archive.add(
      content is String
          ? ArchiveFile.string(name, content)
          : ArchiveFile.bytes(name, Uint8List.fromList(content as List<int>)),
    );
  });
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  late Directory root;
  late ReadingLibrary library;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('reading-test-');
    library = ReadingLibrary(Directory(path.join(root.path, 'reading')));
    await library.load();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('TXT 按章节切分并保存恢复进度', () async {
    final book = await library.importFile(
      name: '测试小说.txt',
      bytes: utf8.encode('第一章 开始\n这是第一章正文。\n\n第二章 继续\n这是第二章正文。'),
    );
    expect(book.kind, ReadingKind.novel);
    expect(book.chapterCount, 2);
    final chapters = await library.localChapters(book);
    expect(chapters.map((chapter) => chapter.title), ['第一章 开始', '第二章 继续']);
    expect(chapters.last.text, contains('第二章正文'));

    await library.saveProgress(book, chapter: 1, offset: 0.5, chapterCount: 2);
    final reopened = ReadingLibrary(library.root);
    await reopened.load();
    expect(reopened.books.single.progressChapter, 1);
    expect(reopened.books.single.progressOffset, 0.5);
  });

  test('GBK 编码 TXT 可读', () async {
    final book = await library.importFile(
      name: 'gbk.txt',
      bytes: gbk.encode('第一章 中文\n这是 GBK 正文。\n第二章 结尾\n结束。'),
    );
    final chapters = await library.localChapters(book);
    expect(chapters.first.title, contains('中文'));
    expect(chapters.first.text, contains('GBK 正文'));
  });

  test('EPUB 解析书名作者与章节', () async {
    final epub = zipOf({
      'mimetype': 'application/epub+zip',
      'META-INF/container.xml':
          '<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles></container>',
      'OEBPS/content.opf': '''
<package><metadata><dc:title>示例 EPUB</dc:title><dc:creator>作者甲</dc:creator></metadata>
<manifest><item id="c1" href="c1.xhtml"/><item id="c2" href="c2.xhtml"/></manifest>
<spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>''',
      'OEBPS/c1.xhtml': '<html><body><h1>第一章</h1><p>正文一</p></body></html>',
      'OEBPS/c2.xhtml': '<html><body><h1>第二章</h1><p>正文二</p></body></html>',
    });
    final book = await library.importFile(name: 'book.epub', bytes: epub);
    expect(book.title, '示例 EPUB');
    expect(book.author, '作者甲');
    final chapters = await library.localChapters(book);
    expect(chapters.length, 2);
    expect(chapters.last.text, contains('正文二'));
  });

  test('CBZ 按子文件夹分话、自然排序页码', () async {
    final png = [137, 80, 78, 71];
    final cbz = zipOf({
      '第1话/10.png': png,
      '第1话/2.png': png,
      '第1话/1.png': png,
      '第2话/1.png': png,
      '说明.txt': 'ignore',
    });
    final book = await library.importFile(name: '漫画.cbz', bytes: cbz);
    expect(book.kind, ReadingKind.comic);
    expect(book.chapterCount, 2);
    final chapters = await library.localChapters(book);
    expect(chapters.length, 2);
    expect(chapters.first.pages.length, 3);
    expect(chapters.first.pages.map(path.basename).toList(), [
      '00000.png',
      '00001.png',
      '00002.png',
    ]);
    await library.saveProgress(book, chapter: 1, page: 0, chapterCount: 2);
    final reopened = ReadingLibrary(library.root);
    await reopened.load();
    expect(reopened.books.single.progressChapter, 1);
  });

  test('漫画图片文件夹导入与删除书架条目', () async {
    final folder = Directory(path.join(root.path, '我的漫画'));
    await Directory(path.join(folder.path, '第1话')).create(recursive: true);
    await File(path.join(folder.path, '第1话', '1.png')).writeAsBytes([1, 2, 3]);
    await File(path.join(folder.path, '第1话', '2.png')).writeAsBytes([4, 5, 6]);
    final book = await library.importComicFolder(folder.path);
    expect(book.title, '我的漫画');
    expect((await library.localChapters(book)).single.pages.length, 2);
    await library.removeBook(book);
    expect(library.books, isEmpty);
    expect(
      await Directory(path.join(library.booksRoot.path, book.id)).exists(),
      isFalse,
    );
    expect(await folder.exists(), isTrue);
  });

  test('不支持的格式和空压缩包给出中文错误', () async {
    await expectLater(
      library.importFile(name: 'a.pdf', bytes: [1, 2, 3]),
      throwsA(isA<ReadingFailure>()),
    );
    await expectLater(
      library.importFile(name: 'a.cbz', bytes: zipOf({'a.txt': 'x'})),
      throwsA(isA<ReadingFailure>()),
    );
  });

  test('阅读设置持久化', () async {
    await library.updateSettings(
      const ReadingSettings(fontSize: 21, paper: 2, comicScroll: true),
    );
    final reopened = ReadingLibrary(library.root);
    await reopened.load();
    expect(reopened.settings.fontSize, 21);
    expect(reopened.settings.paper, 2);
    expect(reopened.settings.comicScroll, isTrue);
  });
}
