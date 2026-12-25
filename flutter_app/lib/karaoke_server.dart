import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class Song {
  const Song({
    required this.uid,
    required this.id,
    required this.title,
  });

  final int uid;
  final String id;
  final String title;

  Map<String, Object> toJson() => {
        'uid': uid,
        'id': id,
        'title': title,
      };
}

class KaraokeServer {
  KaraokeServer({
    required this.youtubeApiKey,
    this.port = 8080,
    this.maxSongs = 30,
    this.dailySearchLimit = 100,
    this.onQueueChanged,
    this.onSearchCountChanged,
  });

  String youtubeApiKey;
  final int port;
  final int maxSongs;
  final int dailySearchLimit;
  final void Function(List<Song> queue)? onQueueChanged;
  final void Function(int used, int remaining)? onSearchCountChanged;

  HttpServer? _server;
  int? _activePort;
  String _remoteHtml = '';
  String _tvHtml = '';
  final List<Song> _queue = [];
  int _nextUid = 1;
  String _searchDayKey = '';
  final Map<String, int> _searchesUsedByKey = {};

  bool get isRunning => _server != null;
  int get activePort => _activePort ?? port;
  List<Song> get queue => List.unmodifiable(_queue);

  String _currentPacificDayKey() {
    final pt = DateTime.now().toUtc().subtract(const Duration(hours: 8));
    return '${pt.year}-${pt.month.toString().padLeft(2, '0')}-${pt.day.toString().padLeft(2, '0')}';
  }

  void _syncSearchDay() {
    final today = _currentPacificDayKey();
    if (_searchDayKey != today) {
      _searchDayKey = today;
      _searchesUsedByKey.clear();
    }
  }

  int get searchesUsedToday {
    _syncSearchDay();
    final key = youtubeApiKey.trim();
    if (key.isEmpty) return 0;
    return _searchesUsedByKey[key] ?? 0;
  }

  int get searchesRemainingToday {
    final remaining = dailySearchLimit - searchesUsedToday;
    return remaining < 0 ? 0 : remaining;
  }

  void recordSearch([String? apiKey]) {
    _syncSearchDay();
    final key = (apiKey ?? youtubeApiKey).trim();
    if (key.isEmpty) return;
    final used = (_searchesUsedByKey[key] ?? 0) + 1;
    _searchesUsedByKey[key] = used;
    if (key == youtubeApiKey.trim()) {
      onSearchCountChanged?.call(used, searchesRemainingToday);
    }
  }

  static final RegExp _videoIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

  Future<void> start({String? preferredIp}) async {
    if (_server != null) return;
    _remoteHtml = await rootBundle.loadString('assets/remote.html');
    _tvHtml = await rootBundle.loadString('assets/tv.html');

    final hosts = <InternetAddress>[
      InternetAddress.anyIPv4,
      if (preferredIp != null && preferredIp.isNotEmpty && preferredIp != '0.0.0.0')
        ?InternetAddress.tryParse(preferredIp),
    ];
    final candidates = <int>[port, port + 1, port + 2, 8888, 0];
    Object? lastError;
    for (final host in hosts) {
      for (final candidate in candidates) {
        try {
          final server = await HttpServer.bind(host, candidate);
          _server = server;
          _activePort = server.port;
          server.listen(_handleRequest);
          return;
        } catch (e) {
          lastError = e;
        }
      }
    }
    throw lastError ?? const SocketException('Could not bind HTTP server');
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _activePort = null;
    await server?.close(force: true);
  }

  void skipOrRemove(int uid) {
    final before = _queue.length;
    _queue.removeWhere((s) => s.uid == uid);
    if (_queue.length != before) {
      onQueueChanged?.call(queue);
    }
  }

  String? addSong(String id, String title) {
    if (!_videoIdPattern.hasMatch(id) || title.length > 400) {
      return 'bad request';
    }
    if (_queue.length >= maxSongs) {
      return 'full';
    }
    _queue.add(Song(uid: _nextUid++, id: id, title: title));
    onQueueChanged?.call(queue);
    return null;
  }

  void clearQueue() {
    if (_queue.isEmpty) return;
    _queue.clear();
    onQueueChanged?.call(queue);
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      switch (path) {
        case '/':
          res.headers.contentType = ContentType.html;
          res.write(_remoteHtml);
        case '/tv':
          res.headers.contentType = ContentType.html;
          res.write(_tvHtml);
        case '/key':
          res.headers.contentType = ContentType.text;
          res.write(youtubeApiKey);
        case '/q':
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(_queue.map((s) => s.toJson()).toList()));
        case '/add':
          if (req.method != 'POST') {
            res.statusCode = HttpStatus.methodNotAllowed;
            res.write('method not allowed');
            break;
          }
          final id = req.uri.queryParameters['id'] ?? '';
          final title = req.uri.queryParameters['title'] ?? '';
          if (!_videoIdPattern.hasMatch(id) || title.length > 400) {
            res.statusCode = HttpStatus.badRequest;
            res.write('bad request');
            break;
          }
          if (_queue.length >= maxSongs) {
            res.statusCode = HttpStatus.conflict;
            res.write('full');
            break;
          }
          _queue.add(Song(uid: _nextUid++, id: id, title: title));
          onQueueChanged?.call(queue);
          res.headers.contentType = ContentType.text;
          res.write('ok');
        case '/done':
          if (req.method != 'POST') {
            res.statusCode = HttpStatus.methodNotAllowed;
            res.write('method not allowed');
            break;
          }
          final uid = int.tryParse(req.uri.queryParameters['uid'] ?? '');
          if (uid != null) {
            skipOrRemove(uid);
          }
          res.headers.contentType = ContentType.text;
          res.write('ok');
        case '/searched':
          if (req.method != 'POST') {
            res.statusCode = HttpStatus.methodNotAllowed;
            res.write('method not allowed');
            break;
          }
          recordSearch();
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({
            'used': searchesUsedToday,
            'remaining': searchesRemainingToday,
            'limit': dailySearchLimit,
          }));
        default:
          res.statusCode = HttpStatus.notFound;
          res.write('not found');
      }
    } catch (e) {
      res.statusCode = HttpStatus.internalServerError;
      res.write('error: $e');
    } finally {
      await res.close();
    }
  }
}
