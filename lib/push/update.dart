import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:dio/dio.dart';

import '../main.dart' show navigatorKey;
import '../utils/storage.dart';

class Update {
  static const _skipVersionKey = 'skip_version';

  static const _latestReleaseUrl =
      'https://api.github.com/repos/EMKL-max/course-helper_ai/releases/latest';
  static const _latestReleasePageUrl =
      'https://github.com/EMKL-max/course-helper_ai/releases/latest';

  static Future<void> checkUpdate({
    bool ignoreSkip = false,
    bool showFeedback = false,
  }) async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;

      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          headers: const {'Accept': 'application/vnd.github+json'},
        ),
      );
      final response = await dio.get(_latestReleaseUrl);
      final data = response.data;
      if (data is! Map<String, dynamic>) {
        if (showFeedback) _showToast('检查更新失败：返回数据异常');
        return;
      }

      final latestVersion =
          data['tag_name']?.toString().replaceFirst(RegExp(r'^[vV]'), '') ?? '';
      final skipVersion = StorageManager.prefs.getString(_skipVersionKey) ?? '';

      if (latestVersion.isEmpty) {
        if (showFeedback) _showToast('暂无已发布的新版本');
        return;
      }

      if ((ignoreSkip || latestVersion != skipVersion) &&
          _isNewerVersion(latestVersion, currentVersion)) {
        final apkUrl = _extractApkDownloadUrl(data);
        final pageUrl =
            data['html_url']?.toString() ?? _latestReleasePageUrl;

        _showUpdateDialog(
          latestVersion: latestVersion,
          currentVersion: currentVersion,
          releaseNotes: (data['body']?.toString().trim().isNotEmpty == true)
              ? data['body'].toString().trim()
              : '暂无更新说明',
          downloadUrl: apkUrl ?? pageUrl,
          releasePageUrl: pageUrl,
        );
      } else if (showFeedback) {
        _showToast('当前已是最新版本 (v$currentVersion)');
      }
    } catch (e) {
      if (showFeedback) {
        _showToast('检查更新失败，请确认网络畅通且仓库已设为公开并发布 Release');
      }
    }
  }

  static String? _extractApkDownloadUrl(Map<String, dynamic> data) {
    final assets = data['assets'];
    if (assets is! List) return null;

    String? fallbackApk;
    for (final item in assets) {
      if (item is! Map) continue;
      final name = item['name']?.toString().toLowerCase() ?? '';
      final url = item['browser_download_url']?.toString();
      if (url == null || url.isEmpty || !name.endsWith('.apk')) continue;
      if (name.contains('arm64')) {
        return url;
      }
      fallbackApk ??= url;
    }
    return fallbackApk;
  }

  static void _showToast(String message) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  static bool _isNewerVersion(String latest, String current) {
    try {
      final latestParts = latest.split('.').map(int.parse).toList();
      final currentParts = current.split('.').map(int.parse).toList();

      for (int i = 0; i < 3; i++) {
        final latestNum = i < latestParts.length ? latestParts[i] : 0;
        final currentNum = i < currentParts.length ? currentParts[i] : 0;

        if (latestNum > currentNum) return true;
        if (latestNum < currentNum) return false;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  static void _showUpdateDialog({
    required String latestVersion,
    required String currentVersion,
    required String releaseNotes,
    required String downloadUrl,
    required String releasePageUrl,
  }) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;

    showDialog(
      context: ctx,
      builder: (context) => AlertDialog(
        title: const Text('发现新版本'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '最新版本：v$latestVersion（当前 v$currentVersion）',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                '更新内容：',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              SelectableText(releaseNotes),
              const SizedBox(height: 10),
              Text(
                '提示：下载安装包后直接覆盖安装即可，原有账号与设置会完整保留。',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await StorageManager.prefs.setString(
                _skipVersionKey,
                latestVersion,
              );
            },
            child: const Text('跳过'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('稍后'),
          ),
          if (downloadUrl != releasePageUrl)
            TextButton(
              onPressed: () async {
                Navigator.pop(context);
                final uri = Uri.parse(releasePageUrl);
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
              child: const Text('发布页'),
            ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(context);
              final uri = Uri.parse(downloadUrl);
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            child: const Text('立即下载'),
          ),
        ],
      ),
    );
  }
}
