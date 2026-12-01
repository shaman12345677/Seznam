import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bookmarkKey = 'vault_security_scoped_bookmark';

/// iOS security-scoped bookmarks so vault in OneDrive/Files stays accessible.
class ScopedAccess {
  static const _channel = MethodChannel('cz.samekt.seznam/scoped_access');

  static bool get isNeeded => Platform.isIOS;

  static Future<void> rememberPath(String path) async {
    if (!isNeeded) return;
    try {
      final bookmark = await _channel.invokeMethod<String>('bookmarkFromPath', path);
      if (bookmark == null || bookmark.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_bookmarkKey, bookmark);
    } catch (_) {
      // Desktop / missing channel — ignore.
    }
  }

  /// Resolves stored bookmark and starts access. Returns usable file path.
  static Future<String?> resolveStoredPath() async {
    if (!isNeeded) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final bookmark = prefs.getString(_bookmarkKey);
      if (bookmark == null || bookmark.isEmpty) return null;
      final path = await _channel.invokeMethod<String>('resolveBookmark', bookmark);
      return path;
    } catch (_) {
      return null;
    }
  }

  static Future<void> stop(String path) async {
    if (!isNeeded) return;
    try {
      await _channel.invokeMethod<void>('stopAccess', path);
    } catch (_) {}
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_bookmarkKey);
    } catch (_) {}
  }
}
