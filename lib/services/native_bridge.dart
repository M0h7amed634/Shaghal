import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/services.dart';

class NativeBridge {
  NativeBridge._();
  static final NativeBridge instance = NativeBridge._();

  static const _channel = MethodChannel('com.yalkhodary.shaghal/native');
  final _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSub;
  bool _initialized = false;

  Future<void> initShareListener(void Function(List<String> urls) onSharedUrls) async {
    if (_initialized) return;
    _initialized = true;

    void handleUri(Uri? uri) {
      if (uri == null) return;
      final q = uri.queryParameters['url'];
      if (q != null && q.trim().isNotEmpty) {
        onSharedUrls([q.trim()]);
        return;
      }
      if (uri.scheme == 'http' || uri.scheme == 'https') {
        onSharedUrls([uri.toString()]);
      }
    }

    if (Platform.isIOS) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onSharedUrls') {
          final arg = call.arguments;
          if (arg is List) {
            final urls = arg
                .whereType<String>()
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
            if (urls.isNotEmpty) onSharedUrls(urls);
          }
        } else if (call.method == 'onSharedUrl') {
          final arg = call.arguments;
          if (arg is String && arg.trim().isNotEmpty) {
            onSharedUrls([arg.trim()]);
          }
        }
      });
      try {
        final pending =
            await _channel.invokeListMethod<String>('consumePendingSharedUrls');
        final urls = (pending ?? const [])
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (urls.isNotEmpty) onSharedUrls(urls);
      } catch (_) {}
    }

    try {
      handleUri(await _appLinks.getInitialLink());
    } catch (_) {}

    _linkSub = _appLinks.uriLinkStream.listen(
      handleUri,
      onError: (_) {},
    );
  }

  Future<void> muxVideoAndAudio({
    required String videoPath,
    required String audioPath,
    required String outputPath,
  }) async {
    final args = [
      '-y', '-i', videoPath, '-i', audioPath, '-c', 'copy', outputPath,
    ];

    if (Platform.isIOS) {
      await _channel.invokeMethod('muxVideoAndAudio', {
        'videoPath': videoPath,
        'audioPath': audioPath,
        'outputPath': outputPath,
      });
    } else if (Platform.isAndroid) {
      await _runWithFFmpegKit(args, 'ffmpeg mux failed');
    } else {
      final res = await Process.run('ffmpeg', args);
      if (res.exitCode != 0) {
        throw Exception('ffmpeg mux failed: ${res.stderr}');
      }
    }
  }

  Future<void> extractAudio({
    required String inputPath,
    required String outputPath,
  }) async {
    final args = [
      '-y', '-i', inputPath, '-vn', '-c:a', 'aac', '-b:a', '192k', outputPath,
    ];

    if (Platform.isIOS) {
      await _channel.invokeMethod('extractAudio', {
        'inputPath': inputPath,
        'outputPath': outputPath,
      });
    } else if (Platform.isAndroid) {
      await _runWithFFmpegKit(args, 'ffmpeg audio extract failed');
    } else {
      final res = await Process.run('ffmpeg', args);
      if (res.exitCode != 0) {
        throw Exception('ffmpeg audio extract failed: ${res.stderr}');
      }
    }
  }

  Future<void> _runWithFFmpegKit(List<String> args, String message) async {
    final session = await FFmpegKit.executeWithArguments(args);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      final logs = await session.getAllLogsAsString();
      throw Exception('$message: ${logs ?? rc}');
    }
  }

  void dispose() {
    _linkSub?.cancel();
    _linkSub = null;
  }
}
