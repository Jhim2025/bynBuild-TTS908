import 'package:shared_preferences/shared_preferences.dart';

class ServerStore {
  static const String _key = 'song_server_url';

  static Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_key);
  }

  static Future<void> save(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, url);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  // لا يُقبل إلا رابط https صالح، لأن أندرويد يمنع HTTP غير المشفّر في الإصدارات النهائية
  static Uri? parse(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null || uri.host.isEmpty || uri.scheme != 'https') return null;
    return uri;
  }
}
