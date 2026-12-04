import 'dart:math' as math;
import 'dart:typed_data';

const int sampleRate = 22050;
const int maxWords = 300;

class Mood {
  const Mood({
    required this.key,
    required this.label,
    required this.bpm,
    required this.scale,
    required this.rootMidi,
  });

  final String key;
  final String label;
  final int bpm;
  final List<int> scale;
  final int rootMidi;
}

const List<Mood> moods = [
  Mood(key: 'calm', label: 'هادئ', bpm: 72, scale: [0, 2, 4, 7, 9], rootMidi: 57),
  Mood(key: 'happy', label: 'مبهج', bpm: 112, scale: [0, 2, 4, 7, 9], rootMidi: 60),
  Mood(key: 'sad', label: 'حزين', bpm: 66, scale: [0, 3, 5, 7, 10], rootMidi: 57),
];

class ComposeError implements Exception {
  ComposeError(this.message);
  final String message;

  @override
  String toString() => message;
}

class ComposedSong {
  ComposedSong({
    required this.wav,
    required this.lines,
    required this.starts,
    required this.seconds,
  });

  final Uint8List wav;
  final List<List<String>> lines;
  final List<double> starts; // بداية كل كلمة بالثواني، بترتيب الكلمات
  final double seconds;
}

// يُستدعى داخل isolate عبر compute حتى لا تتجمّد الواجهة
ComposedSong composeInIsolate((String, String) args) => composeSong(args.$1, args.$2);

ComposedSong composeSong(String lyrics, String moodKey) {
  final mood = moods.firstWhere((m) => m.key == moodKey, orElse: () => moods.first);
  final lines = lyrics
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList())
      .where((l) => l.isNotEmpty)
      .toList();

  final wordCount = lines.fold<int>(0, (sum, l) => sum + l.length);
  if (wordCount == 0) throw ComposeError('اكتب كلماتك أولًا.');
  if (wordCount > maxWords) {
    throw ComposeError('الحد الأقصى $maxWords كلمة في الأغنية الواحدة.');
  }

  // الاختيار مشتق من الكلمات نفسها، فالنص نفسه ينتج اللحن نفسه دائمًا
  final rng = _Lcg(_hash(lyrics) ^ mood.bpm);
  final notes = <_Note>[];
  final starts = <double>[];
  var beat = 0.0;
  var degree = 4;
  final secPerBeat = 60 / mood.bpm;

  for (final line in lines) {
    for (final word in line) {
      final beats = _beatsFor(word);
      degree = (degree + rng.nextInt(5) - 2).clamp(0, 9).toInt();
      final midi = mood.rootMidi + 12 + mood.scale[degree % 5] + 12 * (degree ~/ 5);
      notes.add(_Note(beat, beats, midi));
      starts.add(beat * secPerBeat);
      beat += beats;
    }
    beat += 1.0; // نَفَس بين الأسطر
  }

  final bars = math.max(2, (beat / 4).ceil());
  final seconds = bars * 4 * secPerBeat;
  final buffer = Float64List((seconds * sampleRate).round());

  _renderMelody(buffer, notes, secPerBeat);
  _renderBass(buffer, mood, bars, secPerBeat);
  _renderDrums(buffer, bars, secPerBeat, rng);

  return ComposedSong(
    wav: _wav(_toPcm16(buffer)),
    lines: lines,
    starts: starts,
    seconds: seconds,
  );
}

class _Note {
  const _Note(this.beat, this.beats, this.midi);
  final double beat;
  final double beats;
  final int midi;
}

double _beatsFor(String word) {
  final length = word.runes.length;
  if (length <= 2) return 0.5;
  if (length <= 4) return 1.0;
  if (length <= 6) return 1.5;
  return 2.0;
}

double _hz(int midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();

double _envelope(double t, double dur, double attack, double release) {
  if (t < attack) return t / attack;
  final tail = dur - t;
  if (tail < release) return math.max(0.0, tail / release);
  return 1.0;
}

void _renderMelody(Float64List buffer, List<_Note> notes, double secPerBeat) {
  for (final n in notes) {
    final start = (n.beat * secPerBeat * sampleRate).round();
    final dur = n.beats * secPerBeat;
    final length = (dur * sampleRate).round();
    final freq = _hz(n.midi);
    for (var i = 0; i < length && start + i < buffer.length; i++) {
      final t = i / sampleRate;
      final env = _envelope(t, dur, 0.02, 0.15);
      final v = math.sin(2 * math.pi * freq * t) + 0.25 * math.sin(4 * math.pi * freq * t);
      buffer[start + i] += 0.26 * env * v;
    }
  }
}

void _renderBass(Float64List buffer, Mood mood, int bars, double secPerBeat) {
  const progression = [0, 3, 2, 4]; // درجات السلم للجذور في كل ميزان
  final dur = 4 * secPerBeat;
  final length = (dur * sampleRate).round();
  for (var bar = 0; bar < bars; bar++) {
    final degree = progression[bar % progression.length];
    final freq = _hz(mood.rootMidi + mood.scale[degree % 5] - 12);
    final start = (bar * 4 * secPerBeat * sampleRate).round();
    for (var i = 0; i < length && start + i < buffer.length; i++) {
      final t = i / sampleRate;
      final env = _envelope(t, dur, 0.01, 0.08);
      buffer[start + i] += 0.2 * env * math.sin(2 * math.pi * freq * t);
    }
  }
}

void _renderDrums(Float64List buffer, int bars, double secPerBeat, _Lcg rng) {
  final totalBeats = bars * 4;
  for (var b = 0; b < totalBeats; b++) {
    final t = b * secPerBeat;
    if (b % 2 == 0) _kick(buffer, t);
    _hat(buffer, t, rng);
    _hat(buffer, t + secPerBeat / 2, rng);
  }
}

void _kick(Float64List buffer, double startSec) {
  const dur = 0.18;
  final start = (startSec * sampleRate).round();
  final length = (dur * sampleRate).round();
  var phase = 0.0;
  for (var i = 0; i < length && start + i < buffer.length; i++) {
    final t = i / sampleRate;
    final f = 45 + 65 * math.exp(-t * 25);
    phase += 2 * math.pi * f / sampleRate;
    buffer[start + i] += 0.5 * math.exp(-t * 14) * math.sin(phase);
  }
}

void _hat(Float64List buffer, double startSec, _Lcg rng) {
  const dur = 0.05;
  final start = (startSec * sampleRate).round();
  final length = (dur * sampleRate).round();
  for (var i = 0; i < length && start + i < buffer.length; i++) {
    final t = i / sampleRate;
    final noise = rng.nextDouble() * 2 - 1;
    buffer[start + i] += 0.12 * math.exp(-t * 90) * noise;
  }
}

Int16List _toPcm16(Float64List buffer) {
  var peak = 0.0;
  for (final v in buffer) {
    final a = v.abs();
    if (a > peak) peak = a;
  }
  final scale = peak > 0 ? 0.85 / peak : 0.0;
  final out = Int16List(buffer.length);
  for (var i = 0; i < buffer.length; i++) {
    out[i] = (buffer[i] * scale * 32767).round().clamp(-32768, 32767).toInt();
  }
  return out;
}

Uint8List _wav(Int16List pcm) {
  final dataLength = pcm.length * 2;
  final data = ByteData(44 + dataLength);
  void writeText(int offset, String text) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  writeText(0, 'RIFF');
  data.setUint32(4, 36 + dataLength, Endian.little);
  writeText(8, 'WAVE');
  writeText(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // قناة واحدة
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  writeText(36, 'data');
  data.setUint32(40, dataLength, Endian.little);
  for (var i = 0; i < pcm.length; i++) {
    data.setInt16(44 + i * 2, pcm[i], Endian.little);
  }
  return data.buffer.asUint8List();
}

int _hash(String s) {
  var h = 2166136261;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 16777619) & 0x7fffffff;
  }
  return h;
}

class _Lcg {
  _Lcg(this._state);
  int _state;

  double nextDouble() {
    _state = (_state * 1103515245 + 12345) & 0x7fffffff;
    return _state / 0x7fffffff;
  }

  int nextInt(int max) => (nextDouble() * max).floor();
}
