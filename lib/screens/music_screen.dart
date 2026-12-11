import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../services/storage_backup_service.dart';

enum _MusicMode { audio, video }

class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key});
  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  static const _audioExt = <String>{'mp3','m4a','aac','wav','ogg','oga','flac','opus','amr','3gp','wma'};
  static const _videoExt = <String>{'mp4','mkv','mov','webm','avi','3gp','m4v','mpeg','mpg'};
  final _storage = StorageBackupService.instance;
  late final AudioPlayer _audio;
  StreamSubscription<PlayerState>? _audioSub;
  VideoPlayerController? _video;
  Timer? _sleepTimer;
  String _filter = 'ALL';
  _MusicMode _mode = _MusicMode.audio;
  Map<String, dynamic>? _current;
  List<Map<String, dynamic>> _queue = [];
  int _queueIndex = -1;
  bool _busy = false, _shuffle = false, _repeatOne = false, _advancing = false, _wakeLock = false;
  int _generation = 0;
  String? _sleepText;

  List<Map<String, dynamic>> get _items =>
      _storage.records('music').map((e) => Map<String, dynamic>.from(e)).toList();
  List<String> get _categories => _storage.records('musicCategories')
      .map((e) => (e['name'] ?? '').toString().trim()).where((e) => e.isNotEmpty).toList();
  static const _allFilter = 'ALL';
  static const _recentFilter = 'RECENT';
  static const _favoritesFilter = 'FAVORITES';
  static const _reservedCategoryNames = <String>{
    'all', 'recent', 'recently played', 'favorites',
  };

  String _categoryOf(Map<String, dynamic> item) =>
      (item['category'] ?? 'Other').toString().trim();

  List<Map<String, dynamic>> get _visible {
    final result = _items;
    if (_filter == _recentFilter) {
      result.removeWhere((e) => (e['lastPlayedAt'] ?? '').toString().isEmpty);
      result.sort((a, b) => (b['lastPlayedAt'] ?? '')
          .toString().compareTo((a['lastPlayedAt'] ?? '').toString()));
    } else if (_filter == _favoritesFilter) {
      result.removeWhere((e) => e['isFavorite'] != true);
    } else if (_filter != _allFilter) {
      final selected = _filter.trim().toLowerCase();
      result.removeWhere((e) => _categoryOf(e).toLowerCase() != selected);
    }
    return result;
  }

  bool _isReservedCategory(String value) =>
      _reservedCategoryNames.contains(value.trim().toLowerCase());
  bool _isVideo(Map<String, dynamic> item) => item['mediaType'] == 'video';

  @override
  void initState() {
    super.initState();
    _audio = AudioPlayer();
    _audioSub = _audio.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed &&
          _mode == _MusicMode.audio && !_advancing) unawaited(_advance());
      if (mounted) setState(() {});
    });
    unawaited(_backfillMissingDurations());
  }

  void _toast(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _wake(bool enabled) async {
    if (_wakeLock == enabled) return;
    _wakeLock = enabled;
    try {
      if (enabled) { await WakelockPlus.enable(); } else { await WakelockPlus.disable(); }
    } catch (_) {}
  }
  Future<void> _syncWake() async {
    await _wake(_mode == _MusicMode.video && (_video?.value.isPlaying ?? false));
  }
  void _videoChanged() {
    final controller = _video;
    if (!mounted || controller == null) return;
    if (controller.value.isCompleted && !_advancing) { unawaited(_advance()); return; }
    unawaited(_syncWake());
    setState(() {});
  }
  Future<void> _disposeVideo() async {
    final old = _video;
    _video = null;
    if (old != null) {
      old.removeListener(_videoChanged);
      try { await old.pause(); } catch (_) {}
      await old.dispose();
    }
    await _wake(false);
  }
  Future<void> _markPlayed(Map<String, dynamic> item) async {
    final row = {...item, 'lastPlayedAt': DateTime.now().toIso8601String()};
    await _storage.updateRecord('music', item['id'].toString(), row);
    if (mounted && _current?['id'] == item['id']) setState(() => _current = row);
  }

  Future<void> _playAudio(Map<String, dynamic> item, {Duration position = Duration.zero}) async {
    final token = ++_generation;
    final path = (item['path'] ?? '').toString();
    if (path.isEmpty || !await File(path).exists()) { _toast('Saved media file is missing.'); return; }
    try {
      await _disposeVideo();
      await _audio.stop();
      await _audio.setAudioSource(AudioSource.file(path, tag: MediaItem(
        id: item['id'].toString(),
        album: (item['category'] ?? 'MUSIC').toString(),
        title: (item['title'] ?? 'Untitled').toString(),
      )));
      if (position > Duration.zero) await _audio.seek(position);
      if (!mounted || token != _generation) return;
      setState(() { _current = Map<String, dynamic>.from(item); _mode = _MusicMode.audio; });
      await _audio.play();
      await _markPlayed(item);
    } catch (error) {
      _toast('Cannot play audio track. Unsupported audio codec? ' + error.toString());
    }
  }

  Future<void> _playVideo(Map<String, dynamic> item, {Duration position = Duration.zero}) async {
    final token = ++_generation;
    final path = (item['path'] ?? '').toString();
    if (path.isEmpty || !await File(path).exists()) { _toast('Saved video file is missing.'); return; }
    try {
      await _audio.pause();
      await _disposeVideo();
      final controller = VideoPlayerController.file(File(path));
      _video = controller;
      await controller.initialize();
      if (!mounted || token != _generation) { await controller.dispose(); return; }
      if (position > Duration.zero && position < controller.value.duration) await controller.seekTo(position);
      controller.addListener(_videoChanged);
      setState(() { _current = Map<String, dynamic>.from(item); _mode = _MusicMode.video; });
      await controller.play();
      await _syncWake();
      await _markPlayed(item);
    } catch (error) {
      await _disposeVideo();
      _toast('Cannot play this video format. ' + error.toString());
    }
  }

  Future<void> _switchToAudio() async {
    final item = _current;
    if (item == null || !_isVideo(item) || _mode == _MusicMode.audio) return;
    final pos = _video?.value.position ?? Duration.zero;
    await _playAudio(item, position: pos);
  }
  Future<void> _switchToVideo() async {
    final item = _current;
    if (item == null || !_isVideo(item) || _mode == _MusicMode.video) return;
    final pos = _audio.position;
    await _playVideo(item, position: pos);
  }

  Future<void> _playItem(Map<String, dynamic> item, {List<Map<String, dynamic>>? queue}) async {
    _queue = queue ?? _visible;
    _queueIndex = _queue.indexWhere((e) => e['id'] == item['id']);
    if (_queueIndex < 0) { _queue = [item]; _queueIndex = 0; }
    if (_isVideo(item)) { await _playVideo(item); } else { await _playAudio(item); }
  }
  Future<void> _playAll() async {
    final rows = _visible;
    if (rows.isEmpty) return;
    setState(() {
      _shuffle = false;
      _repeatOne = false;
    });
    await _playItem(rows.first, queue: rows);
  }

  Future<void> _shuffleAll() async {
    final rows = _visible;
    if (rows.isEmpty) return;
    rows.shuffle(math.Random());
    setState(() {
      _shuffle = false;
      _repeatOne = false;
    });
    await _playItem(rows.first, queue: rows);
  }
  Future<void> _advance() async {
    if (_advancing) return;
    _advancing = true;
    try {
      if (_queue.isEmpty || _queueIndex < 0) { await _stop(); return; }
      var next = _queueIndex;
      if (!_repeatOne) {
        if (_shuffle && _queue.length > 1) {
          final options = List<int>.generate(_queue.length, (i) => i).where((i) => i != _queueIndex).toList();
          next = options[math.Random().nextInt(options.length)];
        } else { next++; }
      }
      if (next >= _queue.length) { await _stop(); return; }
      _queueIndex = next;
      final item = _queue[next];
      if (_isVideo(item)) {
        await _playVideo(item);
      } else {
        await _playAudio(item);
      }
    } finally { _advancing = false; }
  }
  Future<void> _previous() async {
    final pos = _mode == _MusicMode.video ? (_video?.value.position ?? Duration.zero) : _audio.position;
    if (pos > const Duration(seconds: 3)) {
      if (_mode == _MusicMode.video) await _video?.seekTo(Duration.zero); else await _audio.seek(Duration.zero);
      return;
    }
    if (_queueIndex <= 0 || _queue.isEmpty) {
      if (_mode == _MusicMode.video) await _video?.seekTo(Duration.zero); else await _audio.seek(Duration.zero);
      return;
    }
    final item = _queue[--_queueIndex];
    if (_isVideo(item) && _mode == _MusicMode.video) await _playVideo(item); else await _playAudio(item);
  }
  Future<void> _stop() async {
    ++_generation;
    _sleepTimer?.cancel(); _sleepTimer = null; _sleepText = null;
    await _disposeVideo();
    await _audio.stop();
    if (mounted) setState(() { _current = null; _mode = _MusicMode.audio; });
  }

  Future<int?> _readDurationMs(String path, {required bool isVideo}) async {
    final file = File(path);
    if (!await file.exists()) return null;

    if (isVideo) {
      VideoPlayerController? controller;
      try {
        controller = VideoPlayerController.file(file);
        await controller.initialize();
        final value = controller.value.duration.inMilliseconds;
        return value > 0 ? value : null;
      } catch (_) {
        return null;
      } finally {
        await controller?.dispose();
      }
    }

    final player = AudioPlayer();
    try {
      await player.setAudioSource(AudioSource.file(path));
      final value = player.duration?.inMilliseconds;
      return value != null && value > 0 ? value : null;
    } catch (_) {
      return null;
    } finally {
      await player.dispose();
    }
  }

  Future<void> _backfillMissingDurations() async {
    // Older library entries predate durationMs. Read their metadata once and
    // save it so the playlist can show duration without opening each track.
    for (final item in _items) {
      if (!mounted) return;
      final stored = item['durationMs'];
      if (stored is num && stored > 0) continue;
      final path = (item['path'] ?? '').toString();
      if (path.isEmpty) continue;
      final durationMs = await _readDurationMs(path, isVideo: _isVideo(item));
      if (!mounted) return;
      if (durationMs != null) {
        await _storage.updateRecord(
          'music',
          item['id'].toString(),
          {...item, 'durationMs': durationMs},
        );
      }
    }
  }

  String _durationLabel(Map<String, dynamic> item) {
    final stored = item['durationMs'];
    if (stored is num && stored > 0) {
      return _time(Duration(milliseconds: stored.toInt()));
    }
    return '--:--';
  }

  Widget _filterChip(String value, String label, {IconData? icon}) {
    final selected = _filter == value;
    return ChoiceChip(
      showCheckmark: false,
      avatar: icon == null
          ? null
          : Icon(icon, size: 17, color: selected ? const Color(0xFF06150E) : const Color(0xFFE4EEE8)),
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() => _filter = value),
      backgroundColor: const Color(0xFF111B18),
      selectedColor: const Color(0xFF35E58C),
      side: BorderSide(
        color: selected ? const Color(0xFF35E58C) : const Color(0xFF293832),
      ),
      labelStyle: TextStyle(
        color: selected ? const Color(0xFF06150E) : const Color(0xFFE4EEE8),
        fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );
  }

  Future<void> _addCategory() async {
    final c = TextEditingController();
    final name = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Create category'),
      content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Category name')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Create')),
      ],
    ));
    c.dispose();
    if (name == null || name.trim().isEmpty) return;
    if (_isReservedCategory(name)) {
      _toast('That name is reserved. Choose a different category name.');
      return;
    }
    if (_categories.any((e) => e.toLowerCase() == name.trim().toLowerCase())) { _toast('Category already exists.'); return; }
    await _storage.addRecord('musicCategories', {
      'id': 'music-category-' + DateTime.now().microsecondsSinceEpoch.toString(),
      'name': name.trim(),
    });
    if (mounted) setState(() => _filter = name.trim());
  }

  Future<String?> _chooseCategory() async {
    final names = _categories;
    if (names.isEmpty) { _toast('Create a category first.'); return null; }
    var selected = names.firstWhere(
      (name) => name.toLowerCase() == _filter.trim().toLowerCase(),
      orElse: () => names.first,
    );
    return showDialog<String>(context: context, builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: const Text('Save in category'),
        content: DropdownButtonFormField<String>(
          initialValue: selected, isExpanded: true,
          items: names.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: (v) { if (v != null) update(() => selected = v); },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, selected), child: const Text('Continue')),
        ],
      ),
    ));
  }

  Future<void> _addMedia() async {
    if (_busy) return;
    final category = await _chooseCategory();
    if (category == null) return;
    setState(() => _busy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom, allowedExtensions: [..._audioExt, ..._videoExt],
        allowMultiple: true, withData: false,
      );
      if (result == null) return;
      var count = 0;
      for (final picked in result.files) {
        final source = picked.path;
        if (source == null || source.isEmpty) continue;
        final ext = p.extension(picked.name).replaceFirst('.', '').toLowerCase();
        final isVideo = _videoExt.contains(ext);
        final isAudio = _audioExt.contains(ext);
        if (!isVideo && !isAudio) continue;
        final id = 'music-' + DateTime.now().microsecondsSinceEpoch.toString() + '-' + count.toString();
        final copy = await _storage.keepFile(source, folder: 'Music', filename: picked.name);
        try {
          final durationMs = await _readDurationMs(copy, isVideo: isVideo);
          await _storage.addRecord('music', {
            'id': id, 'title': p.basenameWithoutExtension(picked.name),
            'fileName': picked.name, 'category': category, 'path': copy,
            'extension': ext, 'mediaType': isVideo ? 'video' : 'audio',
            'sizeBytes': picked.size, 'durationMs': durationMs,
            'isFavorite': false,
          });
          count++;
        } catch (_) {
          final file = File(copy); if (await file.exists()) await file.delete(); rethrow;
        }
      }
      if (mounted && count > 0) {
        setState(() => _filter = category);
        _toast(count.toString() + ' file(s) copied into KHATA/Music. You can delete the originals.');
      } else if (mounted) { _toast('No supported audio or video files were added.'); }
    } catch (e) { _toast('Could not add media: ' + e.toString()); }
    finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _manageCategories() async {
    await showDialog<void>(context: context, builder: (dialog) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: const Text('Manage categories'),
        content: SizedBox(
          width: 420,
          child: ListView(shrinkWrap: true, children: _storage.records('musicCategories').map((row) {
            final id = row['id'].toString(); final name = row['name'].toString();
            return ListTile(
              contentPadding: EdgeInsets.zero, title: Text(name),
              trailing: Wrap(children: [
                IconButton(
                  tooltip: 'Rename', icon: const Icon(Icons.edit_outlined),
                  onPressed: () async {
                    final c = TextEditingController(text: name);
                    final next = await showDialog<String>(context: ctx, builder: (d) => AlertDialog(
                      title: const Text('Rename category'), content: TextField(controller: c, autofocus: true),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
                        FilledButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
                      ],
                    ));
                    c.dispose();
                    if (next == null || next.isEmpty || next == name) return;
                    if (_isReservedCategory(next)) {
                      _toast('That name is reserved. Choose a different category name.');
                      return;
                    }
                    if (_categories.any((e) => e.toLowerCase() == next.toLowerCase() && e != name)) { _toast('Category already exists.'); return; }
                    await _storage.updateRecord('musicCategories', id, {...row, 'name': next});
                    for (final item in _items.where((e) => e['category'] == name)) {
                      await _storage.updateRecord('music', item['id'].toString(), {...item, 'category': next});
                    }
                    if (_filter == name) setState(() => _filter = next);
                    update(() {});
                  },
                ),
                IconButton(
                  tooltip: 'Delete category', icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final fallback = _categories.firstWhere((e) => e != name, orElse: () => 'Other');
                    for (final item in _items.where((e) => e['category'] == name)) {
                      await _storage.updateRecord('music', item['id'].toString(), {...item, 'category': fallback});
                    }
                    await _storage.deleteRecord('musicCategories', id);
                    if (_filter == name) setState(() => _filter = 'ALL');
                    update(() {});
                  },
                ),
              ]),
            );
          }).toList()),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Done'))],
      ),
    ));
  }

  Future<void> _favorite(Map<String, dynamic> item) async {
    await _storage.updateRecord('music', item['id'].toString(), {...item, 'isFavorite': item['isFavorite'] != true});
  }
  Future<void> _delete(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Delete from MUSIC?'),
      content: Text('Delete the KHATA copy of "' + item['title'].toString() + '"? The original will not be touched.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
      ],
    ));
    if (ok != true) return;
    if (_current?['id'] == item['id']) await _stop();
    final path = (item['path'] ?? '').toString();
    final folder = p.normalize(p.join(_storage.root.path, 'Music'));
    final saved = p.normalize(File(path).absolute.path);
    if (path.isNotEmpty && p.isWithin(folder, saved)) {
      final file = File(path); if (await file.exists()) await file.delete();
    }
    await _storage.deleteRecord('music', item['id'].toString());
  }

  Future<void> _sleep() async {
    const options = <int>[15,30,45,60,90];
    final minutes = await showModalBottomSheet<int>(context: context, builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(title: Text('Sleep timer'), subtitle: Text('Stop playback automatically.')),
        ...options.map((m) => ListTile(title: Text(m.toString() + ' minutes'), onTap: () => Navigator.pop(ctx, m))),
        if (_sleepTimer != null) ListTile(title: const Text('Cancel timer'), onTap: () => Navigator.pop(ctx, -1)),
      ]),
    ));
    if (minutes == null) return;
    _sleepTimer?.cancel();
    if (minutes == -1) { setState(() => _sleepText = null); _sleepTimer = null; return; }
    setState(() => _sleepText = minutes.toString() + ' min');
    _sleepTimer = Timer(Duration(minutes: minutes), () async { await _stop(); _toast('Sleep timer finished.'); });
  }

  String _time(Duration d) {
    final h = d.inHours; final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
  Future<void> _openFullscreenVideo() async {
    final controller = _video;
    final item = _current;
    if (controller == null || !controller.value.isInitialized || item == null) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenVideoPage(
          controller: controller,
          title: (item['title'] ?? 'Video').toString(),
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
  }

  Widget _player() {
    final item = _current;
    if (item == null) return const SizedBox.shrink();
    final isVideo = _isVideo(item);
    const accent = Color(0xFF35E58C);
    const muted = Color(0xFFA8B8AF);

    return Container(
      margin: const EdgeInsets.only(top: 18, bottom: 18),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF103B2A), Color(0xFF0B2118), Color(0xFF0A1712)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF176B48), width: 1.1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: const Color(0xFF1D5B40),
                  borderRadius: BorderRadius.circular(17),
                  border: Border.all(color: const Color(0xFF3B8B60)),
                ),
                child: Icon(
                  isVideo ? Icons.videocam_rounded : Icons.music_note_rounded,
                  color: accent,
                  size: 38,
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.graphic_eq_rounded, color: accent, size: 18),
                        SizedBox(width: 6),
                        Text(
                          'NOW PLAYING',
                          style: TextStyle(
                            color: accent,
                            fontWeight: FontWeight.w800,
                            letterSpacing: .5,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Text(
                      (item['title'] ?? 'Untitled').toString(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      (item['category'] ?? 'MUSIC').toString(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: item['isFavorite'] == true ? 'Remove favorite' : 'Add favorite',
                onPressed: () => _favorite(item),
                icon: Icon(
                  item['isFavorite'] == true ? Icons.favorite : Icons.favorite_border,
                  color: item['isFavorite'] == true ? const Color(0xFFFF6680) : Colors.white,
                ),
              ),
              PopupMenuButton<String>(
                iconColor: Colors.white,
                onSelected: (value) {
                  if (value == 'sleep') unawaited(_sleep());
                  if (value == 'stop') unawaited(_stop());
                  if (value == 'delete') unawaited(_delete(item));
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'sleep', child: Text('Sleep timer')),
                  PopupMenuItem(value: 'stop', child: Text('Stop playback')),
                  PopupMenuItem(value: 'delete', child: Text('Delete from MUSIC')),
                ],
              ),
            ],
          ),
          if (isVideo) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SegmentedButton<_MusicMode>(
                  segments: const [
                    ButtonSegment(value: _MusicMode.video, label: Text('VIDEO'), icon: Icon(Icons.videocam_outlined)),
                    ButtonSegment(value: _MusicMode.audio, label: Text('AUDIO'), icon: Icon(Icons.headphones)),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (selection) {
                    if (selection.first == _MusicMode.audio) {
                      unawaited(_switchToAudio());
                    } else {
                      unawaited(_switchToVideo());
                    }
                  },
                  style: SegmentedButton.styleFrom(
                    foregroundColor: Colors.white,
                    selectedForegroundColor: const Color(0xFF06150E),
                    selectedBackgroundColor: accent,
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Full screen',
                  onPressed: _video?.value.isInitialized == true
                      ? _openFullscreenVideo
                      : null,
                  icon: const Icon(Icons.fullscreen_rounded),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (_mode == _MusicMode.video && _video?.value.isInitialized == true) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: AspectRatio(
                aspectRatio: _video!.value.aspectRatio > 0 ? _video!.value.aspectRatio : 16 / 9,
                child: VideoPlayer(_video!),
              ),
            ),
            const SizedBox(height: 8),
            VideoProgressIndicator(
              _video!,
              allowScrubbing: true,
              colors: const VideoProgressColors(
                playedColor: accent,
                bufferedColor: Color(0xFF4D705E),
                backgroundColor: Color(0xFF294537),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  color: Colors.white,
                  onPressed: () {
                    final position = _video!.value.position;
                    _video!.seekTo(
                      position - const Duration(seconds: 10) < Duration.zero
                          ? Duration.zero
                          : position - const Duration(seconds: 10),
                    );
                  },
                  icon: const Icon(Icons.replay_10_rounded),
                ),
                IconButton.filled(
                  style: IconButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: const Color(0xFF06150E),
                  ),
                  onPressed: () async {
                    if (_video!.value.isPlaying) {
                      await _video!.pause();
                    } else {
                      await _video!.play();
                    }
                    await _syncWake();
                  },
                  icon: Icon(_video!.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                ),
                IconButton(
                  color: Colors.white,
                  onPressed: () => _video!.seekTo(_video!.value.position + const Duration(seconds: 10)),
                  icon: const Icon(Icons.forward_10_rounded),
                ),
              ],
            ),
            Center(
              child: Text(
                '${_time(_video!.value.position)} / ${_time(_video!.value.duration)}',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
            ),
          ] else ...[
            StreamBuilder<Duration>(
              stream: _audio.positionStream,
              initialData: _audio.position,
              builder: (context, snapshot) {
                final duration = _audio.duration ?? Duration.zero;
                final maxMs = math.max(1, duration.inMilliseconds).toDouble();
                final position = snapshot.data ?? Duration.zero;
                final value = position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                return Column(
                  children: [
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: accent,
                        inactiveTrackColor: const Color(0xFF456052),
                        thumbColor: accent,
                        overlayColor: accent.withValues(alpha: .16),
                        trackHeight: 4,
                      ),
                      child: Slider(
                        value: value,
                        min: 0,
                        max: maxMs,
                        onChanged: duration == Duration.zero
                            ? null
                            : (next) => _audio.seek(Duration(milliseconds: next.round())),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(_time(position), style: const TextStyle(color: muted, fontSize: 12)),
                        Text(_time(duration), style: const TextStyle(color: muted, fontSize: 12)),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 6),
            StreamBuilder<PlayerState>(
              stream: _audio.playerStateStream,
              initialData: _audio.playerState,
              builder: (context, snapshot) {
                final playing = snapshot.data?.playing ?? false;
                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      tooltip: 'Shuffle',
                      onPressed: () => setState(() => _shuffle = !_shuffle),
                      color: _shuffle ? accent : Colors.white,
                      icon: const Icon(Icons.shuffle_rounded),
                    ),
                    IconButton(
                      tooltip: 'Previous',
                      onPressed: _previous,
                      color: Colors.white,
                      icon: const Icon(Icons.skip_previous_rounded, size: 30),
                    ),
                    IconButton.filled(
                      tooltip: playing ? 'Pause' : 'Play',
                      style: IconButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: const Color(0xFF06150E),
                        minimumSize: const Size(58, 58),
                      ),
                      onPressed: () => playing ? _audio.pause() : _audio.play(),
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 32),
                    ),
                    IconButton(
                      tooltip: 'Next',
                      onPressed: _advance,
                      color: Colors.white,
                      icon: const Icon(Icons.skip_next_rounded, size: 30),
                    ),
                    IconButton(
                      tooltip: 'Repeat current track',
                      onPressed: () => setState(() => _repeatOne = !_repeatOne),
                      color: _repeatOne ? accent : Colors.white,
                      icon: const Icon(Icons.repeat_one_rounded),
                    ),
                  ],
                );
              },
            ),
          ],
          if (isVideo) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _sleep,
                icon: const Icon(Icons.timer_outlined, size: 17),
                label: Text(_sleepText ?? 'Sleep timer'),
                style: TextButton.styleFrom(foregroundColor: Colors.white70),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _mediaRow(Map<String, dynamic> item) {
    final isVideo = _isVideo(item);
    final selected = _current?['id'] == item['id'];
    const accent = Color(0xFF35E58C);

    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFF142B20) : const Color(0xFF111B18),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: selected ? const Color(0xFF268A56) : const Color(0xFF293832),
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        onTap: () => _playItem(item),
        leading: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: const Color(0xFF1D3429),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(
            isVideo ? Icons.videocam_rounded : Icons.music_note_rounded,
            color: accent,
            size: 25,
          ),
        ),
        title: Text(
          (item['title'] ?? 'Untitled').toString(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '${(item['category'] ?? 'Other').toString()}  •  ${isVideo ? 'VIDEO' : 'AUDIO'}  •  ${_durationLabel(item)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFAFBEB5), fontSize: 11.5),
          ),
        ),
        trailing: SizedBox(
          width: 82,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Play',
                onPressed: () => _playItem(item),
                icon: const Icon(Icons.play_circle_outline_rounded, color: accent, size: 28),
              ),
              PopupMenuButton<String>(
                padding: EdgeInsets.zero,
                iconColor: item['isFavorite'] == true ? const Color(0xFFFF6680) : Colors.white70,
                onSelected: (value) {
                  if (value == 'favorite') unawaited(_favorite(item));
                  if (value == 'delete') unawaited(_delete(item));
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'favorite',
                    child: Text(item['isFavorite'] == true ? 'Remove favorite' : 'Add favorite'),
                  ),
                  const PopupMenuItem(value: 'delete', child: Text('Delete from MUSIC')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const background = Color(0xFF070E0B);
    const panel = Color(0xFF111B18);
    const accent = Color(0xFF35E58C);

    final darkTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: accent,
        brightness: Brightness.dark,
        surface: panel,
      ),
      scaffoldBackgroundColor: background,
      cardTheme: CardThemeData(
        color: panel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Color(0xFF293832)),
        ),
      ),
      dividerColor: const Color(0xFF293832),
      iconTheme: const IconThemeData(color: Color(0xFFE8F2EB)),
      textTheme: ThemeData.dark().textTheme.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
    );

    return Theme(
      data: darkTheme,
      child: ValueListenableBuilder<int>(
        valueListenable: _storage.revision,
        builder: (context, revision, _) {
          final items = _visible;
          final categories = _categories;
          return Container(
            color: background,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(15, 8, 15, 24),
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      tooltip: 'Manage categories',
                      onPressed: _manageCategories,
                      icon: const Icon(Icons.tune_rounded),
                      color: Colors.white70,
                    ),
                    IconButton(
                      tooltip: 'Add category',
                      onPressed: _addCategory,
                      icon: const Icon(Icons.create_new_folder_outlined),
                      color: Colors.white70,
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: const Color(0xFF06150E),
                          minimumSize: const Size(0, 52),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
                          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                        ),
                        onPressed: _busy ? null : _addMedia,
                        icon: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF06150E)),
                              )
                            : const Icon(Icons.add_rounded),
                        label: Text(_busy ? 'Copying files...' : 'Add Audio / Video'),
                      ),
                    ),
                    const SizedBox(width: 9),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF607068)),
                        minimumSize: const Size(0, 52),
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17)),
                      ),
                      onPressed: items.isEmpty ? null : _playAll,
                      icon: const Icon(Icons.play_arrow_rounded, color: accent),
                      label: const Text('Play all', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(width: 3),
                    IconButton(
                      tooltip: 'Shuffle all visible music',
                      onPressed: items.isEmpty ? null : _shuffleAll,
                      icon: const Icon(Icons.shuffle_rounded),
                      color: accent,
                    ),
                  ],
                ),
                const SizedBox(height: 17),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filterChip(_allFilter, 'All'),
                      const SizedBox(width: 8),
                      _filterChip(_recentFilter, 'Recently played', icon: Icons.check_rounded),
                      const SizedBox(width: 8),
                      _filterChip(_favoritesFilter, 'Favorites', icon: Icons.star_rounded),
                    ],
                  ),
                ),
                if (categories.isNotEmpty) ...[
                  const SizedBox(height: 9),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ...categories.map((category) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _filterChip(category, category, icon: Icons.folder_outlined),
                        )),
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: const Color(0xFF111B18),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF293832)),
                          ),
                          child: IconButton(
                            tooltip: 'Add category',
                            onPressed: _addCategory,
                            padding: EdgeInsets.zero,
                            icon: const Icon(Icons.add_rounded, color: accent),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                _player(),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'YOUR TRACKS',
                        style: TextStyle(
                          color: Color(0xFFE6F0E9),
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Text(
                      '${items.length} tracks',
                      style: const TextStyle(color: Color(0xFF9AACA1), fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (items.isEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
                    decoration: BoxDecoration(
                      color: panel,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFF293832)),
                    ),
                    child: const Column(
                      children: [
                        Icon(Icons.library_music_outlined, size: 48, color: Color(0xFF6F8B7B)),
                        SizedBox(height: 10),
                        Text(
                          'No music in this category yet',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          textAlign: TextAlign.center,
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Add audio or video files from your phone.',
                          style: TextStyle(color: Color(0xFF9AACA1), fontSize: 12),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  )
                else
                  ...items.map(_mediaRow),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _audioSub?.cancel();
    final old = _video; _video = null;
    if (old != null) { old.removeListener(_videoChanged); unawaited(old.dispose()); }
    unawaited(_audio.dispose());
    unawaited(WakelockPlus.disable());
    super.dispose();
  }
}


class _FullscreenVideoPage extends StatefulWidget {
  const _FullscreenVideoPage({
    required this.controller,
    required this.title,
  });

  final VideoPlayerController controller;
  final String title;

  @override
  State<_FullscreenVideoPage> createState() => _FullscreenVideoPageState();
}

class _FullscreenVideoPageState extends State<_FullscreenVideoPage> {
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    unawaited(SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  @override
  void dispose() {
    // The video controller belongs to MusicScreen; only restore the shell UI.
    unawaited(SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  String _time(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          final ratio = value.aspectRatio > 0 ? value.aspectRatio : 16 / 9;
          final maxDuration = value.duration.inMilliseconds.toDouble();
          final position = value.position.inMilliseconds
              .clamp(0, maxDuration < 1 ? 1 : maxDuration.toInt())
              .toDouble();

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _showControls = !_showControls),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: AspectRatio(
                    aspectRatio: ratio,
                    child: VideoPlayer(widget.controller),
                  ),
                ),
                if (_showControls) ...[
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xCC000000), Colors.transparent],
                        ),
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Exit full screen',
                              onPressed: () => Navigator.of(context).pop(),
                              color: Colors.white,
                              icon: const Icon(Icons.arrow_back_rounded),
                            ),
                            Expanded(
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Exit full screen',
                              onPressed: () => Navigator.of(context).pop(),
                              color: Colors.white,
                              icon: const Icon(Icons.fullscreen_exit_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton.filledTonal(
                          tooltip: 'Back 10 seconds',
                          onPressed: () {
                            final next = value.position - const Duration(seconds: 10);
                            widget.controller.seekTo(next < Duration.zero ? Duration.zero : next);
                          },
                          iconSize: 30,
                          icon: const Icon(Icons.replay_10_rounded),
                        ),
                        const SizedBox(width: 24),
                        IconButton.filled(
                          tooltip: value.isPlaying ? 'Pause' : 'Play',
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFF35E58C),
                            foregroundColor: Colors.black,
                            minimumSize: const Size(68, 68),
                          ),
                          onPressed: () {
                            if (value.isPlaying) {
                              widget.controller.pause();
                            } else {
                              widget.controller.play();
                            }
                          },
                          iconSize: 38,
                          icon: Icon(value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        ),
                        const SizedBox(width: 24),
                        IconButton.filledTonal(
                          tooltip: 'Forward 10 seconds',
                          onPressed: () {
                            final next = value.position + const Duration(seconds: 10);
                            widget.controller.seekTo(
                              next > value.duration ? value.duration : next,
                            );
                          },
                          iconSize: 30,
                          icon: const Icon(Icons.forward_10_rounded),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 12,
                    child: SafeArea(
                      top: false,
                      child: Column(
                        children: [
                          VideoProgressIndicator(
                            widget.controller,
                            allowScrubbing: true,
                            colors: const VideoProgressColors(
                              playedColor: Color(0xFF35E58C),
                              bufferedColor: Color(0xFF82948A),
                              backgroundColor: Color(0xFF53635A),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_time(value.position), style: const TextStyle(color: Colors.white, fontSize: 12)),
                              Text(_time(value.duration), style: const TextStyle(color: Colors.white, fontSize: 12)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
