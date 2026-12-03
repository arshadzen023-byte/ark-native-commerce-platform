import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'wordpress_content_api.dart';

/// Native reader for published WordPress posts/pages and administrator media.
class WordPressContentScreen extends StatefulWidget {
  const WordPressContentScreen({
    super.key,
    required this.resource,
    this.adminToken,
  });

  final String resource;
  final String? adminToken;

  @override
  State<WordPressContentScreen> createState() => _WordPressContentScreenState();
}

class _WordPressContentScreenState extends State<WordPressContentScreen> {
  late final WordPressContentApi _api = WordPressContentApi(adminToken: widget.adminToken);
  final List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _page = 1;
  int _totalPages = 1;

  String get _title => switch (widget.resource) {
        'posts' => 'Latest Posts',
        'pages' => 'Website Pages',
        'media' => 'Media Library',
        _ => 'Website Content',
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    if (more) {
      if (_loadingMore || _page >= _totalPages) return;
      setState(() => _loadingMore = true);
    } else {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
        _items.clear();
      });
    }
    try {
      final result = switch (widget.resource) {
        'posts' => await _api.posts(page: more ? _page + 1 : 1),
        'pages' => await _api.pages(page: more ? _page + 1 : 1),
        'media' => await _api.media(page: more ? _page + 1 : 1),
        _ => throw ArgumentError('Unsupported WordPress content type.'),
      };
      if (!mounted) return;
      setState(() {
        _items.addAll(result.items);
        _page = result.page;
        _totalPages = result.totalPages;
        _loading = false;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  String _plainText(dynamic value) => value
      .toString()
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#8217;', '’')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  Future<void> _openItem(Map<String, dynamic> item) async {
    final title = _plainText(item['title'] ?? 'Website content');
    final content = _plainText(item['content'] ?? item['excerpt'] ?? '');
    final image = (item['featured_image'] ?? item['url'] ?? '').toString();
    final url = Uri.tryParse((item['link'] ?? '').toString());
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (image.startsWith('https://'))
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.network(image, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()),
              ),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            SelectableText(content, style: Theme.of(context).textTheme.bodyLarge),
            if (url != null && const ['https'].contains(url.scheme) && url.host.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => launchUrl(url, mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open on website'),
                ),
              ),
          ],
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.cloud_off_outlined, size: 42),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: () => _load(), child: const Text('Retry')),
                  ]),
                ))
              : _items.isEmpty
                  ? const Center(child: Text('No content found on this website.'))
                  : widget.resource == 'media'
                      ? GridView.builder(
                          padding: const EdgeInsets.all(12),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3, crossAxisSpacing: 9, mainAxisSpacing: 9,
                          ),
                          itemCount: _items.length + (_page < _totalPages ? 1 : 0),
                          itemBuilder: (_, index) {
                            if (index >= _items.length) {
                              return Center(child: IconButton(
                                onPressed: _loadingMore ? null : () => _load(more: true),
                                icon: const Icon(Icons.more_horiz),
                              ));
                            }
                            final item = _items[index];
                            final image = (item['thumbnail'] ?? item['url'] ?? '').toString();
                            return InkWell(
                              onTap: () => _openItem(item),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: image.startsWith('https://')
                                    ? Image.network(image, fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => const Icon(Icons.insert_drive_file_outlined))
                                    : const Icon(Icons.insert_drive_file_outlined),
                              ),
                            );
                          },
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _items.length + (_page < _totalPages ? 1 : 0),
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, index) {
                            if (index >= _items.length) {
                              return Center(child: OutlinedButton(
                                onPressed: _loadingMore ? null : () => _load(more: true),
                                child: Text(_loadingMore ? 'Loading…' : 'Load more'),
                              ));
                            }
                            final item = _items[index];
                            final image = (item['featured_image'] ?? '').toString();
                            return Card(
                              clipBehavior: Clip.antiAlias,
                              child: ListTile(
                                contentPadding: const EdgeInsets.all(12),
                                leading: image.startsWith('https://')
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(image, width: 64, height: 64, fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => const Icon(Icons.article_outlined)),
                                      )
                                    : const Icon(Icons.article_outlined, size: 36),
                                title: Text(_plainText(item['title'] ?? 'Untitled'),
                                  maxLines: 2, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700)),
                                subtitle: Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Text(_plainText(item['excerpt'] ?? ''),
                                    maxLines: 2, overflow: TextOverflow.ellipsis),
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => _openItem(item),
                              ),
                            );
                          },
                        ),
    );
  }
}
