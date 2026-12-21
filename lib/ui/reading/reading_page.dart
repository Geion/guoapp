import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../reading_library.dart';
import '../../reading_modules.dart';
import '../shell/app_shell.dart';
import '../widgets/notice_bar.dart';
import '../widgets/page_header.dart';
import '../widgets/status_view.dart';
import 'reader_page.dart';
import 'reading_modules_page.dart';

class ReadingPage extends StatefulWidget {
  const ReadingPage({super.key, this.library, this.modules});

  final ReadingLibrary? library;
  final ReadingModules? modules;

  @override
  State<ReadingPage> createState() => _ReadingPageState();
}

class _ReadingPageState extends State<ReadingPage> {
  ReadingLibrary? _library;
  ReadingModules? _modules;
  String _error = '';
  int _segment = 0;
  bool _busy = false;
  String _query = '';
  String _moduleFilter = '';
  List<ReadingSourceBook> _sourceBooks = const [];
  bool _sourceLoading = false;
  String _sourceError = '';

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final library = widget.library ?? await ReadingLibrary.open();
      final modules = widget.modules ?? ReadingModules(library);
      if (!modules.loaded) await modules.load();
      if (!mounted) return;
      setState(() {
        _library = library;
        _modules = modules;
      });
      await _loadSource();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _loadSource() async {
    final modules = _modules;
    if (modules == null) return;
    setState(() {
      _sourceLoading = true;
      _sourceError = '';
    });
    try {
      final books = await modules.catalog(
        query: _query,
        moduleId: _moduleFilter,
      );
      if (!mounted) return;
      setState(() {
        _sourceBooks = books;
        _sourceLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sourceError = error is ReadingFailure ? error.message : '$error';
        _sourceLoading = false;
      });
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (error) {
      if (mounted) showReadingError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFile() => _run(() async {
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['txt', 'epub', 'cbz', 'zip'],
      );
    } on PlatformException catch (error) {
      if (error.code == 'explorer_not_found') {
        throw ReadingFailure(tr('当前设备没有系统文件管理器，无法导入本地文件'));
      }
      rethrow;
    }
    if (file == null) return;
    final book = await _library!.importFile(
      name: file.name,
      bytes: await file.readAsBytes(),
    );
    if (!mounted) return;
    setState(() => _segment = 0);
    ScaffoldMessenger.of(context).showSnackBar(
      noticeBar(tr('已加入书架：{0}', [book.title]), kind: NoticeKind.success),
    );
  });

  Future<void> _importFolder() => _run(() async {
    final String? directory;
    try {
      directory = await FilePicker.getDirectoryPath(
        dialogTitle: tr('选择漫画图片文件夹'),
      );
    } on PlatformException catch (error) {
      if (error.code == 'explorer_not_found') {
        throw ReadingFailure(tr('当前设备没有系统文件管理器，无法导入文件夹'));
      }
      rethrow;
    }
    if (directory == null) return;
    final book = await _library!.importComicFolder(directory);
    if (!mounted) return;
    setState(() => _segment = 0);
    ScaffoldMessenger.of(context).showSnackBar(
      noticeBar(tr('已加入书架：{0}', [book.title]), kind: NoticeKind.success),
    );
  });

  void _importMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.upload_file_rounded),
              title: Text(tr('导入小说或漫画文件')),
              subtitle: Text(tr('TXT、EPUB、CBZ、ZIP（漫画图片压缩包）')),
              onTap: () {
                Navigator.pop(context);
                _importFile();
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: Text(tr('导入漫画图片文件夹')),
              subtitle: Text(tr('子文件夹会作为不同话')),
              onTap: () {
                Navigator.pop(context);
                _importFolder();
              },
            ),
            ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: Text(tr('手动添加阅读模块')),
              subtitle: Text(tr('像影视站源一样选择 zip 或输入地址')),
              onTap: () {
                Navigator.pop(context);
                _openModules();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openModules() async {
    await openPage<void>(
      context,
      (_) => ReadingModulesPage(library: _library!, modules: _modules!),
    );
    if (mounted) await _loadSource();
  }

  void _openReader(ReadingBook book) {
    openPage<void>(
      context,
      (_) => ReaderPage(library: _library!, modules: _modules!, book: book),
    );
  }

  Future<void> _removeBook(ReadingBook book) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('从书架删除「{0}」？', [book.title])),
        content: Text(
          book.origin == ReadingOrigin.local
              ? tr('导入到应用内的副本和阅读进度会一起删除，原文件不受影响。')
              : tr('只删除书架条目和阅读进度，模块不受影响。'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (accepted == true) await _run(() => _library!.removeBook(book));
  }

  Widget _cover(String cover, ReadingKind kind, {double width = 64}) {
    final fallback = Container(
      width: width,
      height: width * 1.4,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        kind == ReadingKind.comic
            ? Icons.auto_stories_rounded
            : Icons.menu_book_rounded,
        size: width * 0.42,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    if (cover.isEmpty) return fallback;
    final image = cover.startsWith('http://') || cover.startsWith('https://')
        ? Image.network(
            cover,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          )
        : Image.file(
            File(cover),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(width: width, height: width * 1.4, child: image),
    );
  }

  Widget _shelf() {
    final library = _library!;
    if (library.loadError.isNotEmpty) {
      return StatusView(
        title: tr('书架读取失败'),
        message: library.loadError,
        icon: Icons.error_outline_rounded,
        action: tr('重试'),
        onAction: () => library.load(),
      );
    }
    if (library.books.isEmpty) {
      return StatusView(
        title: tr('书架还是空的'),
        message: tr('导入本地小说或漫画，或者手动添加阅读模块后从书源里挑。'),
        icon: Icons.menu_book_outlined,
        action: tr('导入文件'),
        onAction: _busy ? null : _importFile,
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 190,
        mainAxisExtent: 218,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: library.books.length,
      itemBuilder: (context, index) {
        final book = library.books[index];
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _openReader(book),
            onLongPress: () => _removeBook(book),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _cover(book.cover, book.kind, width: 54),
                      const Spacer(),
                      IconButton(
                        tooltip: tr('删除'),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _removeBook(book),
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      book.kind == ReadingKind.comic ? tr('漫画') : tr('小说'),
                      if (book.author.isNotEmpty) book.author,
                      if (book.origin == ReadingOrigin.module) book.moduleName,
                      if (book.origin == ReadingOrigin.local &&
                          book.format.isNotEmpty)
                        book.format.toUpperCase(),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Spacer(),
                  Text(
                    book.progressLabel,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _sourceDetail(ReadingSourceBook source) async {
    final library = _library!;
    final existing = library.byId(source.shelfId);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _cover(source.cover, source.kind, width: 72),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          source.title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          [
                            source.kind == ReadingKind.comic
                                ? tr('漫画')
                                : tr('小说'),
                            if (source.author.isNotEmpty) source.author,
                            source.moduleName,
                            tr('共 {0} 章', [source.chapterCount]),
                          ].join(' · '),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (source.intro.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(source.intro),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: existing != null
                          ? null
                          : () async {
                              await library.addBook(source.toShelfBook());
                              if (context.mounted) Navigator.pop(context);
                              if (mounted) {
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  noticeBar(
                                    tr('已加入书架：{0}', [source.title]),
                                    kind: NoticeKind.success,
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.bookmark_add_outlined),
                      label: Text(existing != null ? tr('已在书架') : tr('加入书架')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        final book =
                            existing ??
                            await library.addBook(source.toShelfBook());
                        if (context.mounted) Navigator.pop(context);
                        if (mounted) _openReader(book);
                      },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(
                        existing != null && existing.started
                            ? tr('继续阅读')
                            : tr('开始阅读'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _source() {
    final modules = _modules!;
    final enabled = modules.installed
        .where((module) => module.enabled)
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SearchBar(
            hintText: tr('搜索书名或作者'),
            leading: const Icon(Icons.search_rounded),
            onChanged: (value) {
              _query = value;
              _loadSource();
            },
          ),
        ),
        if (enabled.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                ChoiceChip(
                  label: Text(tr('全部模块')),
                  selected: _moduleFilter.isEmpty,
                  onSelected: (_) {
                    setState(() => _moduleFilter = '');
                    _loadSource();
                  },
                ),
                for (final module in enabled) ...[
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(module.manifest.name),
                    selected: _moduleFilter == module.manifest.id,
                    onSelected: (_) {
                      setState(() => _moduleFilter = module.manifest.id);
                      _loadSource();
                    },
                  ),
                ],
              ],
            ),
          ),
        Expanded(
          child: _sourceLoading
              ? StatusView.loading(title: tr('正在加载书源'))
              : _sourceError.isNotEmpty
              ? StatusView(
                  title: tr('书源加载失败'),
                  message: _sourceError,
                  icon: Icons.error_outline_rounded,
                  action: tr('重试'),
                  onAction: _loadSource,
                )
              : enabled.isEmpty
              ? StatusView(
                  title: tr('还没有启用的阅读模块'),
                  message: tr('像添加影视站源一样，手动选择阅读模块 zip 或输入下载地址。'),
                  icon: Icons.extension_outlined,
                  action: tr('手动添加模块'),
                  onAction: _openModules,
                )
              : _sourceBooks.isEmpty
              ? StatusView(
                  title: tr('没有找到书'),
                  message: tr('换个关键词试试，或检查模块是否已启用。'),
                  icon: Icons.search_off_rounded,
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  itemCount: _sourceBooks.length,
                  itemBuilder: (context, index) {
                    final book = _sourceBooks[index];
                    final onShelf = _library!.byId(book.shelfId) != null;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: _cover(book.cover, book.kind, width: 44),
                        title: Text(book.title),
                        subtitle: Text(
                          [
                            book.kind == ReadingKind.comic
                                ? tr('漫画')
                                : tr('小说'),
                            if (book.author.isNotEmpty) book.author,
                            book.moduleName,
                            tr('共 {0} 章', [book.chapterCount]),
                            if (onShelf) tr('已在书架'),
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _sourceDetail(book),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error.isNotEmpty) {
      return Scaffold(
        body: SafeArea(
          child: StatusView(
            title: tr('阅读模块打开失败'),
            message: _error,
            icon: Icons.error_outline_rounded,
            action: tr('重试'),
            onAction: () {
              setState(() => _error = '');
              _open();
            },
          ),
        ),
      );
    }
    if (_library == null || _modules == null) {
      return Scaffold(
        body: SafeArea(child: StatusView.loading(title: tr('正在打开书架'))),
      );
    }
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([_library!, _modules!]),
          builder: (context, _) => Column(
            children: [
              PageHeader(
                title: tr('阅读'),
                actions: [
                  IconButton(
                    tooltip: tr('阅读模块'),
                    onPressed: _openModules,
                    icon: const Icon(Icons.extension_outlined),
                  ),
                  IconButton(
                    tooltip: tr('导入'),
                    onPressed: _busy ? null : _importMenu,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SegmentedButton<int>(
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.bookmarks_outlined),
                      label: Text(tr('书架')),
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.explore_outlined),
                      label: Text(tr('书源')),
                    ),
                  ],
                  selected: {_segment},
                  onSelectionChanged: (values) {
                    setState(() => _segment = values.first);
                    if (_segment == 1) _loadSource();
                  },
                ),
              ),
              Expanded(child: _segment == 0 ? _shelf() : _source()),
            ],
          ),
        ),
      ),
    );
  }
}
