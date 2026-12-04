import 'package:flutter/material.dart';
import '../services/server_store.dart';
import '../services/song_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final TextEditingController _ctrl = TextEditingController();
  String? _message;
  bool _error = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    ServerStore.read().then((url) {
      if (mounted && url != null) _ctrl.text = url;
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _set(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _error = error;
    });
  }

  Future<void> _save() async {
    final uri = ServerStore.parse(_ctrl.text);
    if (uri == null) {
      _set('أدخل رابطًا صحيحًا يبدأ بـ https://', error: true);
      return;
    }
    await ServerStore.save(uri.toString());
    _set('تم حفظ الرابط.');
  }

  Future<void> _test() async {
    final uri = ServerStore.parse(_ctrl.text);
    if (uri == null) {
      _set('أدخل رابطًا صحيحًا يبدأ بـ https:// ثم اختبره.', error: true);
      return;
    }
    setState(() => _checking = true);
    try {
      _set(await SongService.checkServer(uri.toString()));
    } on SongException catch (e) {
      _set(e.message, error: true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _clear() async {
    await ServerStore.clear();
    _ctrl.clear();
    _set('تم حذف الرابط. سيعمل التطبيق بالوضع المحلي.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'الغناء بصوت وموسيقى يحتاج إلى خادم Jhim للأغاني المنشور على الإنترنت. أدخل رابطه هنا. بدون الرابط يعمل التطبيق بلحن محلي بدون صوت.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(
              labelText: 'رابط خادم الأغاني',
              hintText: 'https://example.com',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('حفظ الرابط'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _checking ? null : _test,
            icon: const Icon(Icons.wifi_tethering),
            label: Text(_checking ? 'جارٍ الاختبار…' : 'اختبار الاتصال'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _clear,
            icon: const Icon(Icons.delete_outline),
            label: const Text('حذف الرابط'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              style: TextStyle(color: _error ? theme.colorScheme.error : theme.colorScheme.primary),
            ),
          ],
        ],
      ),
    );
  }
}
