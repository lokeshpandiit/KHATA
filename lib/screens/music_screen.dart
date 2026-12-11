import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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

  List<String> get _filterOptions => [
        _allFilter,
        _recentFilter,
        _favoritesFilter,
        ..._categories,
      ];

  String _filterLabel(String value) {
    if (value == _allFilter) return 'All categories';
    if (value == _recentFilter) return 'Recently played';
    if (value == _favoritesFilter) return 'Favorites';
    return value;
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
          await _storage.addRecord('music', {
            'id': id, 'title': p.basenameWithoutExtension(picked.name),
            'fileName': picked.name, 'category': category, 'path': copy,
            'extension': ext, 'mediaType': isVideo ? 'video' : 'audio',
            'sizeBytes': picked.size, 'isFavorite': false,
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
  String _size(dynamic raw) {
    final n = raw is num ? raw.toInt() : int.tryParse(raw.toString()) ?? 0;
    if (n >= 1024*1024*1024) return (n/(1024*1024*1024)).toStringAsFixed(1) + ' GB';
    if (n >= 1024*1024) return (n/(1024*1024)).toStringAsFixed(1) + ' MB';
    if (n >= 1024) return (n/1024).toStringAsFixed(0) + ' KB';
    return n.toString() + ' B';
  }

  Widget _player() {
    final item = _current;
    if (item == null) return const SizedBox.shrink();
    final isVideo = _isVideo(item);
    return Card(
      margin: const EdgeInsets.only(bottom: 14), clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.graphic_eq, color: Color(0xFF176B52)),
            const SizedBox(width: 8),
            const Expanded(child: Text('NOW PLAYING', style: TextStyle(fontWeight: FontWeight.w800))),
            if (isVideo)
              SegmentedButton<_MusicMode>(
                segments: const [
                  ButtonSegment(value: _MusicMode.video, label: Text('VIDEO'), icon: Icon(Icons.videocam_outlined)),
                  ButtonSegment(value: _MusicMode.audio, label: Text('AUDIO'), icon: Icon(Icons.headphones)),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => s.first == _MusicMode.audio ? unawaited(_switchToAudio()) : unawaited(_switchToVideo()),
              )
            else const Chip(avatar: Icon(Icons.headphones, size: 16), label: Text('AUDIO')),
          ]),
          const SizedBox(height: 12),
          if (_mode == _MusicMode.video && _video?.value.isInitialized == true) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: _video!.value.aspectRatio > 0 ? _video!.value.aspectRatio : 16/9,
                child: VideoPlayer(_video!),
              ),
            ),
            VideoProgressIndicator(_video!, allowScrubbing: true),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(onPressed: () {
                final pos = _video!.value.position;
                _video!.seekTo(pos - const Duration(seconds: 10) < Duration.zero ? Duration.zero : pos - const Duration(seconds: 10));
              }, icon: const Icon(Icons.replay_10)),
              IconButton.filled(onPressed: () async {
                if (_video!.value.isPlaying) { await _video!.pause(); } else { await _video!.play(); }
                await _syncWake();
              }, icon: Icon(_video!.value.isPlaying ? Icons.pause : Icons.play_arrow)),
              IconButton(onPressed: () => _video!.seekTo(_video!.value.position + const Duration(seconds: 10)),
                icon: const Icon(Icons.forward_10)),
            ]),
            Center(child: Text(_time(_video!.value.position) + ' / ' + _time(_video!.value.duration))),
          ] else ...[
            Container(
              width: double.infinity,
              height: 68,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF2ED),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.music_note_rounded,
                size: 36,
                color: Color(0xFF176B52),
              ),
            ),
            StreamBuilder<Duration>(
              stream: _audio.positionStream, initialData: _audio.position,
              builder: (ctx, snap) {
                final duration = _audio.duration ?? Duration.zero;
                final maxMs = math.max(1, duration.inMilliseconds).toDouble();
                final value = (snap.data ?? Duration.zero).inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
                return Column(children: [
                  Slider(value: value, min: 0, max: maxMs,
                    onChanged: duration == Duration.zero ? null : (v) => _audio.seek(Duration(milliseconds: v.round()))),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Text(_time(snap.data ?? Duration.zero)), Text(_time(duration)),
                  ]),
                ]);
              },
            ),
            StreamBuilder<PlayerState>(
              stream: _audio.playerStateStream, initialData: _audio.playerState,
              builder: (ctx, snap) {
                final playing = snap.data?.playing ?? false;
                return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(onPressed: () => setState(() => _shuffle = !_shuffle),
                    color: _shuffle ? const Color(0xFF176B52) : null, icon: const Icon(Icons.shuffle)),
                  IconButton(onPressed: _previous, icon: const Icon(Icons.skip_previous, size: 32)),
                  IconButton.filled(onPressed: () => playing ? _audio.pause() : _audio.play(),
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow)),
                  IconButton(onPressed: _advance, icon: const Icon(Icons.skip_next, size: 32)),
                  IconButton(onPressed: () => setState(() => _repeatOne = !_repeatOne),
                    color: _repeatOne ? const Color(0xFF176B52) : null, icon: const Icon(Icons.repeat_one)),
                ]);
              },
            ),
          ],
          const SizedBox(height: 6),
          Text((item['title'] ?? 'Untitled').toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          Text((item['category'] ?? 'MUSIC').toString(), style: const TextStyle(color: Colors.black54, fontSize: 12)),
          Row(children: [
            TextButton.icon(onPressed: _sleep, icon: const Icon(Icons.timer_outlined), label: Text(_sleepText ?? 'Sleep timer')),
            const Spacer(),
            TextButton.icon(onPressed: _stop, icon: const Icon(Icons.stop_circle_outlined), label: const Text('Stop')),
          ]),
        ]),
      ),
    );
  }

  Widget _mediaRow(Map<String, dynamic> item) {
    final isVideo = _isVideo(item);
    final selected = _current?['id'] == item['id'];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () => _playItem(item),
        leading: CircleAvatar(
          backgroundColor: selected ? const Color(0xFFDCECE2) : const Color(0xFFF0F2F0),
          child: Icon(isVideo ? Icons.play_circle_outline : Icons.music_note, color: const Color(0xFF176B52)),
        ),
        title: Text((item['title'] ?? 'Untitled').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text((item['category'] ?? 'Other').toString() + ' • ' + (isVideo ? 'VIDEO' : 'AUDIO') + ' • ' + _size(item['sizeBytes']),
          maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: PopupMenuButton<String>(
          onSelected: (v) { if (v == 'favorite') unawaited(_favorite(item)); if (v == 'delete') unawaited(_delete(item)); },
          itemBuilder: (ctx) => [
            PopupMenuItem(value: 'favorite', child: Text(item['isFavorite'] == true ? 'Remove favorite' : 'Add to favorites')),
            const PopupMenuItem(value: 'delete', child: Text('Delete from MUSIC')),
          ],
          child: Icon(item['isFavorite'] == true ? Icons.favorite : Icons.more_vert,
            color: item['isFavorite'] == true ? Colors.redAccent : null),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: _storage.revision,
      builder: (ctx, revision, _) {
        final items = _visible;
        return ListView(padding: const EdgeInsets.all(16), children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: 'Manage categories',
                onPressed: _manageCategories,
                icon: const Icon(Icons.tune),
              ),
              IconButton(
                tooltip: 'Add category',
                onPressed: _addCategory,
                icon: const Icon(Icons.create_new_folder_outlined),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(child: FilledButton.icon(
              onPressed: _busy ? null : _addMedia,
              icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add),
              label: Text(_busy ? 'Copying files...' : 'Add Audio / Video'),
            )),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: items.isEmpty ? null : _playAll,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Play all'),
            ),
            IconButton.filledTonal(
              tooltip: 'Shuffle all visible music',
              onPressed: items.isEmpty ? null : _shuffleAll,
              icon: const Icon(Icons.shuffle),
            ),
          ]),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey<String>(_filter),
            initialValue: _filterOptions.contains(_filter) ? _filter : _allFilter,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Show music from',
              prefixIcon: Icon(Icons.library_music_outlined),
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            items: _filterOptions
                .map((value) => DropdownMenuItem<String>(
                      value: value,
                      child: Text(_filterLabel(value), overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (value) {
              if (value != null) setState(() => _filter = value);
            },
          ),
          const SizedBox(height: 8),
          Text(
            '${items.length} item(s) • ${_filterLabel(_filter)}',
            style: const TextStyle(color: Colors.black54, fontSize: 12),
          ),
          const SizedBox(height: 14),
          _player(),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 34),
              child: Column(children: [
                Icon(Icons.library_music_outlined, size: 52, color: Colors.black38),
                SizedBox(height: 10),
                Text('No music in this category yet', style: TextStyle(fontWeight: FontWeight.w700)),
                SizedBox(height: 4),
                Text('Add audio or video files from your phone.', style: TextStyle(color: Colors.black54)),
              ]),
            )
          else ...items.map(_mediaRow),
        ]);
      },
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
