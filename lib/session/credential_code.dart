import 'dart:convert';
import 'dart:io' show ZLibCodec;

import 'package:cookie_jar/cookie_jar.dart';

import '../api/api_service.dart';
import '../api/login.dart';
import '../models/user.dart';
import '../platform.dart';
import 'account.dart';
import 'cookie.dart';

class CredentialCodeException implements Exception {
  final String message;

  const CredentialCodeException(this.message);

  @override
  String toString() => message;
}

class DecodedCredential {
  final PlatformType platform;
  final RainClassroomServerType? server;
  final List<Cookie> cookies;

  const DecodedCredential({
    required this.platform,
    required this.server,
    required this.cookies,
  });

  String get platformLabel {
    if (platform == PlatformType.chaoxing) {
      return '学习通';
    }
    switch (server ?? RainClassroomServerType.yuketang) {
      case RainClassroomServerType.yuketang:
        return '雨课堂';
      case RainClassroomServerType.pro:
        return '荷塘 · 雨课堂';
      case RainClassroomServerType.changjiang:
        return '长江 · 雨课堂';
      case RainClassroomServerType.huanghe:
        return '黄河 · 雨课堂';
    }
  }
}

class CredentialCodeCodec {
  static const String prefix = 'CH1:';
  static final ZLibCodec _deflate = ZLibCodec(raw: true);

  static String _defaultDomain(
    PlatformType platform,
    RainClassroomServerType? server,
  ) {
    if (platform == PlatformType.chaoxing) {
      return '.chaoxing.com';
    }
    final targetServer = server ?? RainClassroomServerType.yuketang;
    return Uri.parse(ApiService.serverBaseUrlMap[targetServer]!).host;
  }

  static Uri _targetUri(
    PlatformType platform,
    RainClassroomServerType? server,
  ) {
    if (platform == PlatformType.chaoxing) {
      return Uri.parse('https://.chaoxing.com');
    }
    final targetServer = server ?? RainClassroomServerType.yuketang;
    return Uri.parse(ApiService.serverBaseUrlMap[targetServer]!);
  }

  static String getServerLabel(RainClassroomServerType server) {
    switch (server) {
      case RainClassroomServerType.yuketang:
        return '雨课堂';
      case RainClassroomServerType.pro:
        return '荷塘 · 雨课堂';
      case RainClassroomServerType.changjiang:
        return '长江 · 雨课堂';
      case RainClassroomServerType.huanghe:
        return '黄河 · 雨课堂';
    }
  }

  /// 将指定已登录账号的精简 Cookie 导出为短凭证码
  static Future<String> exportForUser(User user) async {
    final platform = user.isRainClassroom
        ? PlatformType.rainClassroom
        : PlatformType.chaoxing;
    final server = platform == PlatformType.rainClassroom
        ? PlatformManager().currentServer
        : null;

    final cookies = await CookieManager.getCookiesForUser(user.uid);
    if (cookies.isEmpty) {
      throw const CredentialCodeException('未找到该账号的登录凭证，请重新登录后再试');
    }

    final defaultDomain = _defaultDomain(platform, server);
    final List<List<String>> compactCookies = [];
    final Set<String> seen = {};

    for (final cookie in cookies) {
      final name = cookie.name.trim();
      final value = cookie.value;
      if (name.isEmpty || value.isEmpty) continue;

      final domain = cookie.domain ?? '';
      final path = (cookie.path == null || cookie.path!.isEmpty) ? '/' : cookie.path!;
      final dedupeKey = '$name|$domain|$path';
      if (!seen.add(dedupeKey)) continue;

      final isDefaultDomain = domain.isEmpty || domain == defaultDomain;
      final isDefaultPath = path == '/';

      if (isDefaultDomain && isDefaultPath) {
        compactCookies.add([name, value]);
      } else if (isDefaultPath) {
        compactCookies.add([name, value, domain]);
      } else {
        compactCookies.add([name, value, isDefaultDomain ? '' : domain, path]);
      }
    }

    if (compactCookies.isEmpty) {
      throw const CredentialCodeException('账号登录凭证为空，请重新登录后再试');
    }

    final payload = <String, dynamic>{
      'p': platform == PlatformType.rainClassroom ? 'r' : 'c',
      if (server != null) 's': server.index,
      'k': compactCookies,
    };

    final jsonBytes = utf8.encode(jsonEncode(payload));
    final compressed = _deflate.encode(jsonBytes);
    final encoded = base64Url.encode(compressed).replaceAll('=', '');
    return '$prefix$encoded';
  }

  /// 解码凭证码（支持从整段聊天文本中自动提取 CH1:...）
  static DecodedCredential decode(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const CredentialCodeException('请输入凭证码');
    }

    final match = RegExp(r'CH1:[A-Za-z0-9_-]+').firstMatch(trimmed);
    if (match == null) {
      throw const CredentialCodeException('凭证码格式不正确，应以 CH1: 开头');
    }

    final token = match.group(0)!;
    final body = token.substring(prefix.length);

    try {
      final normalized = base64Url.normalize(body);
      final compressed = base64Url.decode(normalized);
      final jsonStr = utf8.decode(_deflate.decode(compressed));
      final decoded = jsonDecode(jsonStr);

      if (decoded is! Map<String, dynamic>) {
        throw const CredentialCodeException('凭证码内容损坏');
      }

      final p = decoded['p'];
      late final PlatformType platform;
      if (p == 'c') {
        platform = PlatformType.chaoxing;
      } else if (p == 'r') {
        platform = PlatformType.rainClassroom;
      } else {
        throw const CredentialCodeException('凭证码包含未知平台类型');
      }

      RainClassroomServerType? server;
      if (platform == PlatformType.rainClassroom) {
        final s = decoded['s'];
        if (s is int && s >= 0 && s < RainClassroomServerType.values.length) {
          server = RainClassroomServerType.values[s];
        } else {
          server = RainClassroomServerType.yuketang;
        }
      }

      final rawCookies = decoded['k'];
      if (rawCookies is! List || rawCookies.isEmpty) {
        throw const CredentialCodeException('凭证码中缺少登录信息');
      }

      final defaultDomain = _defaultDomain(platform, server);
      final List<Cookie> cookies = [];

      for (final item in rawCookies) {
        if (item is! List || item.length < 2) continue;
        final name = item[0].toString();
        final value = item[1].toString();
        if (name.isEmpty) continue;

        final cookie = Cookie(name, value);
        final domain = item.length >= 3 ? item[2].toString() : '';
        final path = item.length >= 4 ? item[3].toString() : '/';
        cookie.domain = domain.isNotEmpty ? domain : defaultDomain;
        cookie.path = path.isNotEmpty ? path : '/';
        cookies.add(cookie);
      }

      if (cookies.isEmpty) {
        throw const CredentialCodeException('凭证码中无有效 Cookie');
      }

      return DecodedCredential(
        platform: platform,
        server: server,
        cookies: cookies,
      );
    } on CredentialCodeException {
      rethrow;
    } catch (_) {
      throw const CredentialCodeException('凭证码解析失败，请确认已完整复制');
    }
  }

  /// 通过凭证码验证并导入账号到多账号列表
  static Future<User> importFromCode(String rawInput) async {
    final decoded = decode(rawInput);

    // 自动切换到凭证码对应的雨课堂服务器与平台
    if (decoded.platform == PlatformType.rainClassroom && decoded.server != null) {
      await PlatformManager().setServer(decoded.server!);
    }
    await PlatformManager().setPlatform(decoded.platform);

    final uri = _targetUri(decoded.platform, decoded.server);
    await CookieManager.setTempCookies(decoded.cookies, uri: uri);

    try {
      final User? user = decoded.platform == PlatformType.chaoxing
          ? await CXLoginApi(User.empty).getUserInfo()
          : await RCLoginApi(User.empty).getUserInfo();

      if (user == null) {
        await CookieManager.clearTempCookies();
        throw const CredentialCodeException('凭证码已失效或无效，请让账号主人重新登录后再导出');
      }

      await AccountManager.addAccount(user);
      return user;
    } on CredentialCodeException {
      rethrow;
    } catch (e) {
      await CookieManager.clearTempCookies();
      throw CredentialCodeException('导入验证失败：$e');
    }
  }
}
