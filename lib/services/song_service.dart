import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

class SongException implements Exception {
  SongException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SongService {
  // يرسل الكلمات والأسلوب إلى خادمنا، والخادم يحتفظ بالمفتاح ويتصل بخدمة الموسيقى
  static Future<Uint8List> generate({
    required String serverUrl,
    required String lyrics,
    required String style,
  }) async {
    final base = serverUrl.endsWith('/') ? serverUrl.substring(0, serverUrl.length - 1) : serverUrl;
    final res = await _post(Uri.parse('$base/api/songs'), {'lyrics': lyrics, 'style': style});

    Map<String, dynamic> data;
    try {
      data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      data = <String, dynamic>{};
    }
    if (res.statusCode != 200) {
      throw SongException((data['error'] as String?) ?? 'فشل توليد الأغنية (${res.statusCode}).');
    }
    final audio = data['audio'] as String?;
    if (audio == null || !audio.contains(',')) {
      throw SongException('لم يُرجع الخادم ملف صوت صالحًا.');
    }
    return base64Decode(audio.substring(audio.indexOf(',') + 1));
  }

  // يرجع true إذا كان الخادم يعمل ومفتاح الموسيقى مضبوطًا
  static Future<String> checkServer(String serverUrl) async {
    final base = serverUrl.endsWith('/') ? serverUrl.substring(0, serverUrl.length - 1) : serverUrl;
    final res = await _get(Uri.parse('$base/api/status'));
    if (res.statusCode != 200) throw SongException('الخادم رد برمز ${res.statusCode}.');
    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    return data['configured'] == true
        ? 'الخادم يعمل، ومفتاح الموسيقى مضبوط.'
        : 'الخادم يعمل، لكن مفتاح خدمة الموسيقى غير مضبوط على الخادم.';
  }

  static Future<http.Response> _post(Uri uri, Map<String, dynamic> body) async {
    try {
      return await http
          .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(minutes: 6));
    } catch (_) {
      throw SongException('تعذّر الوصول إلى الخادم. تحقق من الإنترنت ومن رابط الخادم في الإعدادات.');
    }
  }

  static Future<http.Response> _get(Uri uri) async {
    try {
      return await http.get(uri).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw SongException('تعذّر الوصول إلى الخادم. تحقق من الإنترنت ومن الرابط.');
    }
  }
}
