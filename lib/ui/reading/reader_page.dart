import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../reading_library.dart';
import '../../reading_modules.dart';
import '../widgets/notice_bar.dart';
import '../widgets/status_view.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.library,
    required this.modules,
    required this.book,
  });

  final ReadingLibrary library;
  final ReadingModules modules;
  final ReadingBook book;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  List<ReadingChapter> _chapters = const [];
  String _error = '';
  bool _loading = true;
  late int _chapter = widget.book.progressChapter;
  late int _page = widget.book.progressPage;
  final _scroll = ScrollController();
  PageController? _pageController;
  Timer? _saveTimer;
  bool _restored = false;

  ReadingChapter? get _current => _chapters.isEmpty
      ? null
      : _chapters[_chapter.clamp(0, _chapters.length - 1)];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _scroll.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final chapters = widget.book.origin == ReadingOrigin.module
          ? await widget.modules.chapters(widget.book)
          : await widget.library.localChapters(widget.book);
      if (!mounted) return;
      setState(() {
        _chapters = chapters;
        _chapter = _chapter.clamp(0, chapters.length - 1);
        final pages = chapters[_chapter].pages.length;
        _page = pages == 0 ? 0 : _page.clamp(0, pages - 1);
        _pageController = PageController(initialPage: _page);
        _loading = false;
      });
      await widget.library.saveProgress(
        widget.book,
        chapter: _chapter,
        page: _page,
        chapterCount: chapters.length,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) => _restoreScroll());
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ReadingFailure ? error.message : '$error';
        _loading = false;
      });
    }
  }

  void _restoreScroll() {
    if (_restored || !_scroll.hasClients) return;
    _restored = true;
    final max = _scroll.position.maxScrollExtent;
    if (max > 0 && widget.book.progressOffset > 0) {
      _scroll.jumpTo(max * widget.book.progressOffset);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (widget.book.kind == ReadingKind.comic &&
        !widget.library.settings.comicScroll) {
      return;
    }
    final max = _scroll.position.maxScrollExtent;
    final offset = max <= 0
        ? 0.0
        : (_scroll.offset / max).clamp(0.0, 1.0).toDouble();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () {
      widget.library.saveProgress(
        widget.book,
        chapter: _chapter,
        offset: offset,
        chapterCount: _chapters.length,
      );
    });
  }

  Future<void> _goChapter(int index) async {
    if (index < 0 || index >= _chapters.length) return;
    setState(() {
      _chapter = index;
      _page = 0;
      _restored = true;
    });
    _pageController?.dispose();
    _pageController = PageController();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await widget.library.saveProgress(
      widget.book,
      chapter: index,
      page: 0,
      offset: 0,
      chapterCount: _chapters.length,
    );
  }

  Future<void> _pickChapter() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: _chapters.length,
          itemBuilder: (context, index) => ListTile(
            selected: index == _chapter,
            leading: Text('${index + 1}'),
            title: Text(
              _chapters[index].title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => Navigator.pop(context, index),
          ),
        ),
      ),
    );
    if (picked != null) await _goChapter(picked);
  }

  void _showSettings() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          final settings = widget.library.settings;
          Future<void> update(ReadingSettings next) async {
            await widget.library.updateSettings(next);
            if (mounted) setState(() {});
            setSheetState(() {});
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('阅读设置'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text(tr('字号')),
                      const Spacer(),
                      IconButton(
                        tooltip: tr('减小字号'),
                        onPressed: () => update(
                          settings.copyWith(
                            fontSize: (settings.fontSize - 1)
                                .clamp(13, 30)
                                .toDouble(),
                          ),
                        ),
                        icon: const Icon(Icons.text_decrease_rounded),
                      ),
                      Text('${settings.fontSize.round()}'),
                      IconButton(
                        tooltip: tr('增大字号'),
                        onPressed: () => update(
                          settings.copyWith(
                            fontSize: (settings.fontSize + 1)
                                .clamp(13, 30)
                                .toDouble(),
                          ),
                        ),
                        icon: const Icon(Icons.text_increase_rounded),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text(tr('行距')),
                      Expanded(
                        child: Slider(
                          value: settings.lineHeight,
                          min: 1.3,
                          max: 2.4,
                          divisions: 11,
                          label: settings.lineHeight.toStringAsFixed(1),
                          onChanged: (value) =>
                              update(settings.copyWith(lineHeight: value)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 0, label: Text(tr('纸白'))),
                      ButtonSegment(value: 1, label: Text(tr('护眼'))),
                      ButtonSegment(value: 2, label: Text(tr('夜间'))),
                    ],
                    selected: {settings.paper},
                    onSelectionChanged: (values) =>
                        update(settings.copyWith(paper: values.first)),
                  ),
                  if (widget.book.kind == ReadingKind.comic) ...[
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('漫画上下滚动')),
                      subtitle: Text(tr('关闭时左右翻页')),
                      value: settings.comicScroll,
                      onChanged: (value) =>
                          update(settings.copyWith(comicScroll: value)),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  (Color, Color) get _paperColors => switch (widget.library.settings.paper) {
    1 => (const Color(0xFFE8F0E4), const Color(0xFF243028)),
    2 => (const Color(0xFF16181D), const Color(0xFFD8DADE)),
    _ => (const Color(0xFFFAF7F0), const Color(0xFF26221C)),
  };

  Widget _pageImage(String source) {
    final Widget image =
        source.startsWith('http://') || source.startsWith('https://')
        ? Image.network(
            source,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => _brokenPage(),
            loadingBuilder: (context, child, progress) => progress == null
                ? child
                : const Center(child: CircularProgressIndicator()),
          )
        : Image.file(
            File(source),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => _brokenPage(),
          );
    return InteractiveViewer(maxScale: 4, child: Center(child: image));
  }

  Widget _brokenPage() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.broken_image_outlined, size: 48),
        const SizedBox(height: 8),
        Text(tr('这一页图片加载失败')),
      ],
    ),
  );

  Widget _comicBody(ReadingChapter chapter) {
    if (chapter.pages.isEmpty) {
      return StatusView(
        title: tr('这一话没有图片'),
        icon: Icons.image_not_supported_outlined,
      );
    }
    if (widget.library.settings.comicScroll) {
      return ListView.builder(
        controller: _scroll,
        itemCount: chapter.pages.length,
        itemBuilder: (context, index) => AspectRatio(
          aspectRatio: 0.72,
          child: _pageImage(chapter.pages[index]),
        ),
      );
    }
    return Stack(
      children: [
        PageView.builder(
          controller: _pageController,
          itemCount: chapter.pages.length,
          onPageChanged: (index) {
            setState(() => _page = index);
            widget.library.saveProgress(
              widget.book,
              chapter: _chapter,
              page: index,
              chapterCount: _chapters.length,
            );
          },
          itemBuilder: (context, index) => _pageImage(chapter.pages[index]),
        ),
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: 72,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => _pageController?.previousPage(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOut,
            ),
          ),
        ),
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: 72,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => _pageController?.nextPage(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOut,
            ),
          ),
        ),
      ],
    );
  }

  Widget _novelBody(ReadingChapter chapter) {
    final (background, foreground) = _paperColors;
    final settings = widget.library.settings;
    return ColoredBox(
      color: background,
      child: SelectionArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 48),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chapter.title,
                      style: TextStyle(
                        color: foreground,
                        fontSize: settings.fontSize + 5,
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      chapter.text.isEmpty ? tr('（本章暂无内容）') : chapter.text,
                      style: TextStyle(
                        color: foreground,
                        fontSize: settings.fontSize,
                        height: settings.lineHeight,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chapter = _current;
    final isComic = widget.book.kind == ReadingKind.comic;
    return Scaffold(
      backgroundColor: isComic ? Colors.black : _paperColors.$1,
      appBar: AppBar(
        backgroundColor: isComic ? Colors.black : _paperColors.$1,
        foregroundColor: isComic ? Colors.white : _paperColors.$2,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (chapter != null)
              Text(
                isComic && chapter.pages.isNotEmpty
                    ? '${chapter.title} · ${_page + 1} / ${chapter.pages.length}'
                    : chapter.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: tr('目录'),
            onPressed: _chapters.isEmpty ? null : _pickChapter,
            icon: const Icon(Icons.list_rounded),
          ),
          IconButton(
            tooltip: tr('阅读设置'),
            onPressed: _showSettings,
            icon: const Icon(Icons.text_fields_rounded),
          ),
        ],
      ),
      body: _loading
          ? StatusView.loading(title: tr('正在打开'))
          : _error.isNotEmpty
          ? StatusView(
              title: tr('打不开这本书'),
              message: _error,
              icon: Icons.menu_book_outlined,
              action: tr('重试'),
              onAction: () {
                setState(() {
                  _loading = true;
                  _error = '';
                });
                _load();
              },
            )
          : chapter == null
          ? StatusView(title: tr('没有可读内容'), icon: Icons.menu_book_outlined)
          : isComic
          ? _comicBody(chapter)
          : _novelBody(chapter),
      bottomNavigationBar: _chapters.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _chapter > 0
                            ? () => _goChapter(_chapter - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                        label: Text(isComic ? tr('上一话') : tr('上一章')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text('${_chapter + 1} / ${_chapters.length}'),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _chapter + 1 < _chapters.length
                            ? () => _goChapter(_chapter + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                        label: Text(isComic ? tr('下一话') : tr('下一章')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

void showReadingError(BuildContext context, Object error) {
  final message = error is ReadingFailure ? error.message : '$error';
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(noticeBar(message, kind: NoticeKind.error));
  HapticFeedback.lightImpact();
}
