class SongStyle {
  const SongStyle({
    required this.key,
    required this.label,
    required this.mood,
  });

  final String key; // يجب أن يطابق مفاتيح الخادم
  final String label;
  final String mood; // مزاج اللحن المحلي الاحتياطي
}

const List<SongStyle> songStyles = [
  SongStyle(key: 'pop', label: 'بوب', mood: 'happy'),
  SongStyle(key: 'khaleeji', label: 'خليجي', mood: 'calm'),
  SongStyle(key: 'ballad', label: 'بالاد', mood: 'sad'),
  SongStyle(key: 'hiphop', label: 'راب عربي', mood: 'happy'),
];
