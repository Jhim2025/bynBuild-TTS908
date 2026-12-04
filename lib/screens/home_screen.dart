import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../music/composer.dart';
import '../music/styles.dart';
import '../services/server_store.dart';
import '../services/song_service.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _lyricsCtrl = TextEditingController();
  final AudioPlayer _player = AudioPlayer();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _ticker;

  String? _serverUrl;
  String _styleKey = songStyles.first.key;
  bool _busy = false;
  int _elapsed = 0;
  Uint8List? _audio;
  bool _audioIsRemote = false;
  ComposedSong? _local;
  PlayerState _state = PlayerState.stopped;
  Duration _pos = Duration.zero;
  Duration _dur = Duration.zero;
  int _currentWord = -1;

  @override
  void initState() {
    super.initState();
    _loadServer();
    _subs.add(_player.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _state = s);
    }));
    _subs.add(_player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _dur = d);
    }));
    _subs.add(_player.onPositionChanged.listen((p) {
      if (mounted) _onPosition(p);
    }));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    _lyricsCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadServer() async {
    final url = await ServerStore.read();
    if (mounted) setState(() => _serverUrl = url);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _onPosition(Duration p) {
    final secs = p.inMilliseconds / 1000;
    var index = -1;
    final starts = _local?.starts;
    if (starts != null) {
      for (var i = 0; i < starts.length; i++) {
        if (starts[i] <= secs) {
          index = i;
        } else {
          break;
        }
      }
    }
    setState(() {
      _pos = p;
      _currentWord = index;
    });
  }

  Future<void> _generate() async {
    final text = _lyricsCtrl.text.trim();
    if (text.isEmpty) {
      _snack('اكتب الكلمات أولًا.');
      return;
    }
    final style = songStyles.firstWhere((s) => s.key == _styleKey);
    final url = _serverUrl;

    await _player.stop();
    setState(() {
      _busy = true;
      _elapsed = 0;
      _audio = null;
      _local = null;
      _pos = Duration.zero;
      _dur = Duration.zero;
      _currentWord = -1;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsed++);
    });

    try {
      if (url != null) {
        final bytes = await SongService.generate(serverUrl: url, lyrics: text, style: style.key);
        if (!mounted) return;
        setState(() {
          _audio = bytes;
          _audioIsRemote = true;
        });
      } else {
        final song = await compute(composeInIsolate, (text, style.mood));
        if (!mounted) return;
        setState(() {
          _local = song;
          _audio = song.wav;
          _audioIsRemote = false;
        });
      }
    } on SongException catch (e) {
      _snack(e.message);
    } on ComposeError catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('حدث خطأ أثناء التوليد. حاول مرة أخرى.');
    } finally {
      _ticker?.cancel();
      _ticker = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePlay() async {
    final audio = _audio;
    if (audio == null) return;
    try {
      if (_state == PlayerState.playing) {
        await _player.pause();
      } else if (_state == PlayerState.paused) {
        await _player.resume();
      } else {
        await _player.play(BytesSource(audio));
      }
    } catch (_) {
      _snack('تعذّر تشغيل الصوت على هذا الجهاز.');
    }
  }

  Future<void> _save() async {
    final audio = _audio;
    if (audio == null) return;
    final ext = _audioIsRemote ? 'mp3' : 'wav';
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/jhim_song_${DateTime.now().millisecondsSinceEpoch}.$ext');
      await file.writeAsBytes(audio, flush: true);
      _snack('تم الحفظ: ${file.path}');
    } catch (_) {
      _snack('تعذّر حفظ الأغنية على الهاتف.');
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
    await _loadServer();
  }

  String _formatTime(Duration d) {
    final total = d.inSeconds;
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الفنان Jhim'),
        actions: [
          IconButton(
            tooltip: 'الإعدادات',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _composerCard(),
          if (_busy) ...[
            const SizedBox(height: 16),
            _progressCard(),
          ],
          if (_audio != null) ...[
            const SizedBox(height: 16),
            _playerCard(),
          ],
        ],
      ),
    );
  }

  Widget _composerCard() {
    final theme = Theme.of(context);
    final remote = _serverUrl != null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('اكتب كلمات أغنيتك', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              controller: _lyricsCtrl,
              minLines: 5,
              maxLines: 12,
              maxLength: 3000,
              decoration: const InputDecoration(
                hintText: 'اكتب الكلمات، وكل سطر بيت أو مقطع',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Text('الأسلوب', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in songStyles)
                  ChoiceChip(
                    label: Text(s.label),
                    selected: _styleKey == s.key,
                    onSelected: (_) => setState(() => _styleKey = s.key),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              remote
                  ? 'وضع الغناء: تُنشأ الأغنية بصوت وموسيقى عبر خادم الأغاني.'
                  : 'وضع محلي: يُنتج لحنًا بلا صوت. أضف رابط الخادم في الإعدادات للغناء.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: const Icon(Icons.music_note),
              label: Text(_busy ? 'جارٍ التوليد…' : 'ولّد الأغنية'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _progressCard() {
    final remote = _serverUrl != null;
    final text = remote
        ? 'جارٍ إنشاء الأغنية بالصوت والموسيقى… مضى $_elapsed ثانية. قد يستغرق ذلك دقيقتين أو أكثر.'
        : 'جارٍ تلحين الكلمات… مضى $_elapsed ثانية.';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(text),
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }

  Widget _playerCard() {
    final theme = Theme.of(context);
    final playing = _state == PlayerState.playing;
    final local = _local;
    final maxMs = _dur.inMilliseconds > 0 ? _dur.inMilliseconds.toDouble() : 1.0;
    final posMs = _pos.inMilliseconds.toDouble();
    var index = 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (local != null)
              for (final line in local.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final word in line) _wordChip(word, index++, theme),
                    ],
                  ),
                ),
            const SizedBox(height: 12),
            Row(
              children: [
                IconButton.filled(
                  tooltip: playing ? 'إيقاف مؤقت' : 'تشغيل',
                  onPressed: _togglePlay,
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Slider(
                    value: posMs > maxMs ? maxMs : posMs,
                    max: maxMs,
                    onChanged: (v) => setState(() => _pos = Duration(milliseconds: v.round())),
                    onChangeEnd: (v) => _player.seek(Duration(milliseconds: v.round())),
                  ),
                ),
                Text('${_formatTime(_pos)} / ${_formatTime(_dur)}'),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save_alt),
              label: const Text('حفظ الأغنية'),
            ),
            const SizedBox(height: 8),
            Text(
              _audioIsRemote
                  ? 'أُنشئت هذه الأغنية بواسطة خدمة موسيقى بالذكاء الاصطناعي من كلماتك.'
                  : 'لحن محلي بلا صوت مغنٍّ.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _wordChip(String word, int i, ThemeData theme) {
    final active = i == _currentWord;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: active ? theme.colorScheme.primary : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        word,
        style: TextStyle(
          fontSize: 18,
          color: active ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}
