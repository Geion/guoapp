import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_language.dart';
import '../../reading_library.dart';
import '../../reading_modules.dart';
import '../widgets/notice_bar.dart';
import '../widgets/page_header.dart';
import '../widgets/status_view.dart';
import 'reader_page.dart';

class ReadingModulesPage extends StatefulWidget {
  const ReadingModulesPage({
    super.key,
    required this.library,
    required this.modules,
  });

  final ReadingLibrary library;
  final ReadingModules modules;

  @override
  State<ReadingModulesPage> createState() => _ReadingModulesPageState();
}

class _ReadingModulesPageState extends State<ReadingModulesPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!widget.modules.loaded) widget.modules.load();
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

  Future<bool> _confirmInstall(PreparedReadingModule prepared) async {
    final manifest = prepared.manifest;
    final existing = widget.modules.installed.any(
      (module) => module.manifest.id == manifest.id,
    );
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(existing ? tr('覆盖安装阅读模块？') : tr('安装阅读模块？')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${manifest.name}${manifest.version.isEmpty ? '' : ' ${manifest.version}'}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              tr('类型：{0} · 共 {1} 本', [manifest.typeLabel, prepared.bookCount]),
            ),
            if (manifest.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(manifest.description),
            ],
            if (manifest.adult) ...[
              const SizedBox(height: 8),
              Text(
                tr('该模块标为限制级内容'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              manifest.hosts.isEmpty
                  ? tr('该模块不访问网络，内容都在模块包内。')
                  : tr('该模块会访问：{0}', [manifest.hosts.join(tr('、'))]),
            ),
            const SizedBox(height: 8),
            Text(tr('只安装可信来源的模块。')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('安装')),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _installPrepared(PreparedReadingModule prepared) async {
    if (!await _confirmInstall(prepared) || !mounted) return;
    await widget.modules.install(prepared);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      noticeBar(
        tr('已安装「{0}」，到 阅读 › 书源 就能看', [prepared.manifest.name]),
        kind: NoticeKind.success,
      ),
    );
  }

  Future<void> _installFile() => _run(() async {
    final PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
    } on PlatformException catch (error) {
      if (error.code == 'explorer_not_found') {
        throw ReadingFailure(tr('当前设备没有系统文件管理器，请用「输入下载地址」'));
      }
      rethrow;
    }
    if (file == null) return;
    final bytes = await file.readAsBytes();
    await _installPrepared(widget.modules.prepare(bytes));
  });

  Future<void> _installAddress() async {
    final controller = TextEditingController();
    final address = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('输入下载地址')),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            hintText: 'https://example.com/reading-module.zip',
            labelText: tr('阅读模块 zip 地址'),
          ),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(tr('下载并安装')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (address == null || address.trim().isEmpty) return;
    await _run(() async {
      final prepared = await widget.modules.prepareFromUrl(address);
      await _installPrepared(prepared);
    });
  }

  Future<void> _uninstall(InstalledReadingModule module) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('卸载「{0}」？', [module.manifest.name])),
        content: Text(tr('书架里来自这个模块的书会保留，但卸载后打不开，重新安装后恢复。')),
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
            child: Text(tr('卸载')),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    await _run(() => widget.modules.uninstall(module.manifest.id));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('阅读模块'))),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: widget.modules,
        builder: (context, _) {
          final installed = widget.modules.installed;
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              PageHeader(title: tr('阅读模块')),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  tr(
                    '和影视站源一样手动添加：选择本地 zip 模块包，或输入模块包下载地址。模块格式见仓库 reading_module_example 目录。',
                  ),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : _installFile,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: Text(tr('选择本地文件')),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _installAddress,
                      icon: const Icon(Icons.link_rounded),
                      label: Text(tr('输入下载地址')),
                    ),
                    if (_busy) const CircularProgressIndicator(),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              if (!widget.modules.loaded)
                StatusView.loading(title: tr('正在读取已安装模块'))
              else if (installed.isEmpty)
                StatusView(
                  title: tr('还没有阅读模块'),
                  message: tr('手动添加一个小说或漫画模块后，就能在「阅读 › 书源」里浏览、搜索和阅读。'),
                  icon: Icons.extension_outlined,
                  action: tr('选择本地文件'),
                  onAction: _busy ? null : _installFile,
                )
              else
                for (final module in installed)
                  Card(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: ListTile(
                      leading: Icon(
                        module.manifest.type == 'comic'
                            ? Icons.auto_stories_rounded
                            : Icons.menu_book_rounded,
                      ),
                      title: Text(
                        '${module.manifest.name}${module.manifest.version.isEmpty ? '' : ' ${module.manifest.version}'}',
                      ),
                      subtitle: Text(
                        [
                          module.manifest.typeLabel,
                          tr('共 {0} 本', [module.bookCount]),
                          if (module.manifest.adult) tr('限制级'),
                          if (module.manifest.description.isNotEmpty)
                            module.manifest.description,
                          if (module.manifest.hosts.isNotEmpty)
                            tr('访问：{0}', [module.manifest.hosts.join(tr('、'))]),
                        ].join(' · '),
                      ),
                      isThreeLine: module.manifest.description.isNotEmpty,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: module.enabled,
                            onChanged: _busy
                                ? null
                                : (value) => _run(
                                    () => widget.modules.setEnabled(
                                      module.manifest.id,
                                      value,
                                    ),
                                  ),
                          ),
                          IconButton(
                            tooltip: tr('卸载'),
                            onPressed: _busy ? null : () => _uninstall(module),
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          );
        },
      ),
    ),
  );
}
