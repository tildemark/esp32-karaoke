import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'karaoke_server.dart';
import 'splash_screen.dart';

void main() {
  runApp(const KaraokeHostApp());
}

class KaraokeHostApp extends StatelessWidget {
  const KaraokeHostApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SingQ',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFFD60A),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF14213D),
        useMaterial3: true,
      ),
      home: const SplashScreen(nextPage: HostHomePage()),
    );
  }
}

class HostHomePage extends StatefulWidget {
  const HostHomePage({super.key});

  @override
  State<HostHomePage> createState() => _HostHomePageState();
}

class _HostHomePageState extends State<HostHomePage> {
  static const String _defaultApiKey = String.fromEnvironment('YOUTUBE_API_KEY');
  final TextEditingController _apiKeyController = TextEditingController(
    text: _defaultApiKey,
  );
  final TextEditingController _searchController = TextEditingController();
  late final KaraokeServer _server;

  String? _localIp;
  String? _statusMessage;
  bool _running = false;
  bool _showApiKeyField = true;
  bool _showQrCodes = true;
  bool _searching = false;
  String? _searchMessage;
  List<Map<String, String>> _searchResults = const [];
  List<Song> _queue = const [];

  @override
  void initState() {
    super.initState();
    _server = KaraokeServer(
      youtubeApiKey: '',
      port: 8080,
      onQueueChanged: (queue) {
        if (mounted) {
          setState(() => _queue = queue);
        }
      },
    );
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _searchController.dispose();
    _server.stop();
    super.dispose();
  }

  Future<void> _searchSongs() async {
    final term = _searchController.text.trim();
    final apiKey = _apiKeyController.text.trim();
    if (term.isEmpty) return;
    if (apiKey.isEmpty) {
      setState(() {
        _searchMessage = 'Enter your YouTube API key first.';
        _searchResults = const [];
      });
      return;
    }

    setState(() {
      _searching = true;
      _searchMessage = 'Searching…';
      _searchResults = const [];
    });

    final client = HttpClient();
    try {
      final uri = Uri.https('www.googleapis.com', '/youtube/v3/search', {
        'part': 'snippet',
        'type': 'video',
        'videoEmbeddable': 'true',
        'maxResults': '10',
        'q': '$term karaoke',
        'key': apiKey,
      });
      final req = await client.getUrl(uri);
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;

      if (json['error'] != null) {
        final msg = (json['error'] as Map<String, dynamic>)['message'] ?? 'Unknown error';
        setState(() {
          _searchMessage = 'Search failed: $msg';
          _searching = false;
        });
        return;
      }

      final items = (json['items'] as List<dynamic>? ?? [])
          .cast<Map<String, dynamic>>()
          .map((item) {
            final idMap = item['id'] as Map<String, dynamic>? ?? const {};
            final snippet = item['snippet'] as Map<String, dynamic>? ?? const {};
            final thumbs = snippet['thumbnails'] as Map<String, dynamic>? ?? const {};
            final defThumb = thumbs['default'] as Map<String, dynamic>? ?? const {};
            final title = (snippet['title'] as String? ?? '')
                .replaceAll('&amp;', '&')
                .replaceAll('&quot;', '"')
                .replaceAll('&#39;', "'")
                .replaceAll('&lt;', '<')
                .replaceAll('&gt;', '>');
            return {
              'id': idMap['videoId'] as String? ?? '',
              'title': title,
              'thumb': defThumb['url'] as String? ?? '',
            };
          })
          .where((v) => v['id']!.isNotEmpty)
          .toList();

      setState(() {
        _searchResults = items;
        _searchMessage = items.isEmpty ? 'No songs found. Try other words.' : null;
        _searching = false;
      });
    } catch (e) {
      setState(() {
        _searchMessage = 'Search failed: $e';
        _searching = false;
      });
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _findLocalIp() async {
    try {
      final wifiIp = await NetworkInfo().getWifiIP();
      if (wifiIp != null && wifiIp.isNotEmpty && wifiIp != '0.0.0.0') {
        return wifiIp;
      }
    } catch (_) {
      // Fall back to scanning network interfaces.
    }

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address != '0.0.0.0') {
            return addr.address;
          }
        }
      }
    } catch (_) {
      // Ignore interface enumeration errors.
    }
    return null;
  }

  Future<void> _toggleServer() async {
    if (_running) {
      await _server.stop();
      setState(() {
        _running = false;
        _statusMessage = 'Server stopped.';
      });
      return;
    }

    final apiKey = _apiKeyController.text.trim();
    _server.youtubeApiKey = apiKey;

    try {
      final ip = await _findLocalIp();
      await _server.start();
      setState(() {
        _localIp = ip;
        _running = true;
        _statusMessage = apiKey.isEmpty
            ? 'Running, but YouTube API key is empty.'
            : 'Server running on port ${_server.port}.';
      });
    } catch (e) {
      setState(() {
        _statusMessage = 'Failed to start server: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = _localIp ?? '<phone-ip>';
    final remoteUrl = 'http://$host:${_server.port}';
    final tvUrl = '$remoteUrl/tv';

    return Scaffold(
      appBar: AppBar(
        title: const Text('SingQ'),
        backgroundColor: const Color(0xFF14213D),
        actions: [
          IconButton(
            tooltip: _showApiKeyField ? 'Hide API key' : 'Show API key',
            icon: Icon(_showApiKeyField ? Icons.key_off : Icons.key),
            onPressed: () {
              setState(() => _showApiKeyField = !_showApiKeyField);
            },
          ),
          if (_running)
            IconButton(
              tooltip: _showQrCodes ? 'Hide QR codes' : 'Show QR codes',
              icon: Icon(_showQrCodes ? Icons.qr_code_2_outlined : Icons.qr_code_2),
              onPressed: () {
                setState(() => _showQrCodes = !_showQrCodes);
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_showApiKeyField) ...[
            TextField(
              controller: _apiKeyController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'YouTube Data API v3 Key',
                border: OutlineInputBorder(),
                helperText: 'Keep empty only if testing the queue UI.',
              ),
              onChanged: (value) {
                _server.youtubeApiKey = value.trim();
              },
            ),
            const SizedBox(height: 12),
          ],
          FilledButton.icon(
            onPressed: _toggleServer,
            style: FilledButton.styleFrom(
              backgroundColor: _running ? Colors.redAccent : const Color(0xFFFFD60A),
              foregroundColor: _running ? Colors.white : const Color(0xFF14213D),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            icon: Icon(_running ? Icons.stop : Icons.play_arrow),
            label: Text(_running ? 'Stop Server' : 'Start Karaoke Server'),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _statusMessage!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (_running) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Connect',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() => _showQrCodes = !_showQrCodes);
                  },
                  icon: Icon(_showQrCodes ? Icons.visibility_off : Icons.qr_code_2),
                  label: Text(_showQrCodes ? 'Hide QR' : 'Show QR'),
                ),
              ],
            ),
            if (_showQrCodes) ...[
              const SizedBox(height: 4),
              _UrlQrCard(
                title: 'Phones (Remote)',
                url: remoteUrl,
              ),
              const SizedBox(height: 12),
              _UrlQrCard(
                title: 'TV / Laptop Player',
                url: tvUrl,
              ),
            ],
          ],
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    labelText: 'Search karaoke song',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _searchSongs(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _searching ? null : _searchSongs,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFFD60A),
                  foregroundColor: const Color(0xFF14213D),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                ),
                child: const Text('Search'),
              ),
            ],
          ),
          if (_searchMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _searchMessage!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (_searchResults.isNotEmpty) ...[
            const SizedBox(height: 8),
            ..._searchResults.map((song) {
              final id = song['id']!;
              final title = song['title']!;
              final thumb = song['thumb']!;
              return Card(
                color: const Color(0xFF1D2D50),
                child: ListTile(
                  leading: thumb.isNotEmpty
                      ? Image.network(thumb, width: 64, fit: BoxFit.cover)
                      : null,
                  title: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFFFD60A),
                      foregroundColor: const Color(0xFF14213D),
                    ),
                    onPressed: () {
                      final trimmedTitle =
                          title.length > 90 ? title.substring(0, 90) : title;
                      final err = _server.addSong(id, trimmedTitle);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            err == null ? 'Added: $trimmedTitle' : 'Queue is full',
                          ),
                          duration: const Duration(seconds: 1),
                        ),
                      );
                    },
                    child: const Text('Add'),
                  ),
                ),
              );
            }),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Queue (${_queue.length}/${_server.maxSongs})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_queue.isNotEmpty)
                TextButton(
                  onPressed: _server.clearQueue,
                  child: const Text('Clear'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_queue.isEmpty)
            const Text('No songs yet. Open the remote URL on a phone to add songs.')
          else
            ..._queue.asMap().entries.map((entry) {
              final index = entry.key;
              final song = entry.value;
              return Card(
                color: const Color(0xFF1D2D50),
                child: ListTile(
                  title: Text(
                    index == 0 ? 'Now playing: ${song.title}' : '$index. ${song.title}',
                  ),
                  subtitle: Text(song.id),
                  trailing: TextButton(
                    onPressed: () => _server.skipOrRemove(song.uid),
                    child: Text(index == 0 ? 'Skip' : 'Remove'),
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

class _UrlQrCard extends StatelessWidget {
  const _UrlQrCard({
    required this.title,
    required this.url,
  });

  final String title;
  final String url;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: const Color(0xFF1D2D50),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(6),
              child: QrImageView(
                data: url,
                size: 96,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  SelectableText(
                    url,
                    style: const TextStyle(
                      color: Color(0xFFFFD60A),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
