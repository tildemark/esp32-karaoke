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
  static const String _sharedApiKey = 'AIzaSyBZnOpHbjcmiVCneUxBGcCyOl7lfe-K2oc';
  static const int _sharedSearchLimit = 5;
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
  bool _useSharedApiKey = _defaultApiKey.isEmpty;
  bool _searching = false;
  String? _searchMessage;
  List<Map<String, String>> _searchResults = const [];
  int _sharedSearchesUsed = 0;
  int _sharedSearchesBonus = 0;
  int _searchesRemaining = 100;
  List<Song> _queue = const [];

  int get _effectiveSharedLimit => _sharedSearchLimit + _sharedSearchesBonus;
  bool get _sharedKeyDisabled => _sharedSearchesUsed >= _effectiveSharedLimit;
  int get _sharedSearchesRemaining =>
      (_effectiveSharedLimit - _sharedSearchesUsed)
          .clamp(0, _effectiveSharedLimit);

  // Placeholder for Google AdMob RewardedAd.
  // TODO: Integrate `google_mobile_ads` and grant +5 searches inside
  // `onUserEarnedReward`.
  void _showRewardedAdPlaceholder() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1D2D50),
        title: const Text('Watch Ad for +5 Searches'),
        content: const Text(
          'AdMob placeholder: once configured, watching a rewarded video ad '
          'will unlock 5 more trial searches.\n\n'
          'Tap below to simulate earning the reward.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFFD60A),
              foregroundColor: const Color(0xFF14213D),
            ),
            onPressed: () {
              Navigator.of(context).pop();
              setState(() {
                _sharedSearchesBonus += 5;
                _useSharedApiKey = true;
                _server.youtubeApiKey = _activeApiKey;
                _searchMessage = 'Unlocked +5 trial searches (AdMob placeholder).';
              });
            },
            child: const Text('Simulate Ad (+5)'),
          ),
        ],
      ),
    );
  }

  String get _activeApiKey =>
      _useSharedApiKey ? _sharedApiKey : _apiKeyController.text.trim();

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
      onSearchCountChanged: (used, remaining) {
        if (mounted) {
          setState(() => _searchesRemaining = remaining);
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
    final apiKey = _activeApiKey;
    if (term.isEmpty) return;
    if (_useSharedApiKey && _sharedKeyDisabled) {
      setState(() {
        _useSharedApiKey = false;
        _server.youtubeApiKey = _activeApiKey;
        _searchesRemaining = _server.searchesRemainingToday;
        _searchMessage =
            'Shared trial limit ($_effectiveSharedLimit searches) reached. Watch an ad for +5 more or enter your own YouTube Data API v3 key.';
        _searchResults = const [];
      });
      return;
    }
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
        final isQuota = msg.toString().toLowerCase().contains('quota');
        setState(() {
          _searchMessage = isQuota && _useSharedApiKey
              ? 'Shared API key quota exhausted. Switch to "Use my own API key" above.'
              : 'Search failed: $msg';
          _searching = false;
        });
        return;
      }

      _server.recordSearch(apiKey);
      if (_useSharedApiKey) {
        _sharedSearchesUsed++;
        if (_sharedKeyDisabled) {
          _useSharedApiKey = false;
          _server.youtubeApiKey = _activeApiKey;
          _searchesRemaining = _server.searchesRemainingToday;
        }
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

    final apiKey = _activeApiKey;
    _server.youtubeApiKey = apiKey;

    try {
      final ip = await _findLocalIp();
      await _server.start(preferredIp: ip);
      setState(() {
        _localIp = ip;
        _running = true;
        _statusMessage = apiKey.isEmpty
            ? 'Running, but YouTube API key is empty.'
            : 'Server running on port ${_server.activePort}.';
      });
    } catch (e) {
      setState(() {
        _statusMessage = 'Failed to start server: $e';
      });
    }
  }

  void _showTutorialDialog() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1D2D50),
        title: const Text('SingQ Setup Guide'),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '1. Output Mic to Windows Speakers',
                style: TextStyle(
                  color: Color(0xFFFFD60A),
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              SizedBox(height: 6),
              Text(
                '• Open Sound Settings → More sound settings (or press Win + R and run mmsys.cpl).\n'
                '• Go to the Recording tab, right-click your microphone, and select Properties.\n'
                '• Open the Listen tab and check "Listen to this device".\n'
                '• Open the Advanced (or Enhancements) tab and disable Audio Enhancements.\n'
                '• Click Apply, then OK.',
                style: TextStyle(fontSize: 13.5, height: 1.45),
              ),
              SizedBox(height: 16),
              Text(
                '2. Get a YouTube Data API v3 Key',
                style: TextStyle(
                  color: Color(0xFFFFD60A),
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              SizedBox(height: 6),
              Text(
                '• Open console.cloud.google.com and create a project.\n'
                '• Search for "YouTube Data API v3" and click Enable.\n'
                '• Go to APIs & Services → Credentials → Create credentials → API key.\n'
                '• Under API restrictions, select only YouTube Data API v3.\n'
                '• Copy the key and paste it into SingQ.\n\n'
                'Default free quota: 100 searches/day (resets at midnight Pacific Time).',
                style: TextStyle(fontSize: 13.5, height: 1.45),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text(
              'Got it',
              style: TextStyle(color: Color(0xFFFFD60A)),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final host = _localIp ?? '<phone-ip>';
    final remoteUrl = 'http://$host:${_server.activePort}';
    final tvUrl = '$remoteUrl/tv';

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/singq_logo.png',
              width: 28,
              height: 28,
              fit: BoxFit.contain,
            ),
            const SizedBox(width: 8),
            const Text('SingQ'),
          ],
        ),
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
          IconButton(
            tooltip: 'Setup Guide',
            icon: const Icon(Icons.help_outline),
            onPressed: _showTutorialDialog,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_showApiKeyField) ...[
            DropdownButtonFormField<bool>(
              initialValue: _useSharedApiKey,
              decoration: const InputDecoration(
                labelText: 'YouTube API Key Source',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                DropdownMenuItem(
                  value: true,
                  enabled: !_sharedKeyDisabled,
                  child: Text(
                    _sharedKeyDisabled
                        ? 'Shared API key ($_sharedSearchesUsed/$_effectiveSharedLimit used - disabled)'
                        : 'Shared API key ($_sharedSearchesRemaining/$_effectiveSharedLimit left)',
                  ),
                ),
                const DropdownMenuItem(
                  value: false,
                  child: Text('Use my own API key'),
                ),
              ],
              onChanged: (value) {
                if (value == null || (value && _sharedKeyDisabled)) return;
                setState(() {
                  _useSharedApiKey = value;
                  _server.youtubeApiKey = _activeApiKey;
                  _searchesRemaining = _server.searchesRemainingToday;
                });
              },
            ),
            if (!_useSharedApiKey) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _apiKeyController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'YouTube Data API v3 Key',
                  border: OutlineInputBorder(),
                  helperText: 'Keep empty only if testing the queue UI.',
                ),
                onChanged: (value) {
                  setState(() {
                    _server.youtubeApiKey = value.trim();
                    _searchesRemaining = _server.searchesRemainingToday;
                  });
                },
              ),
            ],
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
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  _useSharedApiKey
                      ? 'Trial searches left: $_sharedSearchesRemaining / $_effectiveSharedLimit'
                      : 'Daily API searches left: $_searchesRemaining / ${_server.dailySearchLimit}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: (_useSharedApiKey
                                    ? _sharedSearchesRemaining <= 2
                                    : _searchesRemaining <= 15)
                            ? Colors.orangeAccent
                            : const Color(0xFFB8C4E0),
                      ),
                ),
              ),
              TextButton.icon(
                onPressed: _showRewardedAdPlaceholder,
                icon: const Icon(Icons.ondemand_video, size: 16),
                label: const Text('Watch ad (+5)'),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFFFD60A),
                  visualDensity: VisualDensity.compact,
                ),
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
