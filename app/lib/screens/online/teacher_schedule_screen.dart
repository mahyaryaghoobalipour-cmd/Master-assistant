import 'dart:convert';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../logic/join_link.dart';
import '../../logic/online_room_service.dart';
import '../../widgets/app_background.dart';
import '../../widgets/tr_text.dart';
import 'teaching_room_screen.dart';

const Color _neon = Color(0xFF39FF14);
const Color _linkBlue = Color(0xFF4FC3F7);

/// Teacher page: create a meeting room now or schedule one, share its link,
/// cancel (deactivate) it and undo.
class TeacherScheduleScreen extends StatefulWidget {
  const TeacherScheduleScreen({super.key});

  @override
  State<TeacherScheduleScreen> createState() => _TeacherScheduleScreenState();
}

class _TeacherScheduleScreenState extends State<TeacherScheduleScreen> {
  static const _key = 'teacher_rooms_v2';
  List<Map<String, dynamic>> _items = [];
  late final TextEditingController _name;
  DateTime _start = DateTime.now().add(const Duration(hours: 1));
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: 'Class-${100 + Random().nextInt(900)}');
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _fmt(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}  ${_two(d.hour)}:${_two(d.minute)}';

  static String _hashtag(String raw) {
    var t = raw.trim().replaceAll(RegExp(r'\s+'), '_').replaceAll('#', '');
    if (t.isEmpty) t = 'Class';
    return '#$t';
  }

  void _sort() {
    _items.sort((a, b) => '${b['startAt']}'.compareTo('${a['startAt']}'));
  }

  Future<void> _load() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw != null) {
        _items = (jsonDecode(raw) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (_) {}
    _sort();
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_key, jsonEncode(_items));
    } catch (_) {}
  }

  Future<void> _ensureAuth() async {
    if (FirebaseAuth.instance.currentUser == null) {
      await FirebaseAuth.instance.signInAnonymously();
    }
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d != null) setState(() => _start = DateTime(d.year, d.month, d.day, _start.hour, _start.minute));
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_start));
    if (t != null) setState(() => _start = DateTime(_start.year, _start.month, _start.day, t.hour, t.minute));
  }

  Future<void> _schedule() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _ensureAuth();
      final name = _hashtag(_name.text);
      final code = await OnlineRoomService.createTeachingRoom(
        isPrivate: true,
        withVideo: true,
        roomName: name,
        scheduledAt: _start,
      );
      _items.add({'code': code, 'name': name, 'startAt': _start.toUtc().toIso8601String(), 'cancelled': false});
      _sort();
      await _save();
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: TrText('Session scheduled')));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _busy = false;
        });
      }
    }
  }

  Future<void> _goOnline() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _ensureAuth();
      final name = _hashtag(_name.text);
      final code = await OnlineRoomService.createTeachingRoom(
        isPrivate: true,
        withVideo: true,
        roomName: name,
      );
      _items.add({'code': code, 'name': name, 'startAt': DateTime.now().toUtc().toIso8601String(), 'cancelled': false});
      _sort();
      await _save();
      if (!mounted) return;
      setState(() => _busy = false);
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TeachingRoomScreen(roomCode: code)));
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _busy = false;
        });
      }
    }
  }

  Future<void> _setCancelled(String code, bool value) async {
    try {
      await OnlineRoomService.setRoomCancelled(code, value);
    } catch (_) {}
    for (final it in _items) {
      if (it['code'] == code) it['cancelled'] = value;
    }
    await _save();
    if (mounted) setState(() {});
  }

  Future<void> _cancel(String code) async {
    await _setCancelled(code, true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const TrText('Session cancelled'),
        action: SnackBarAction(label: 'UNDO', onPressed: () => _setCancelled(code, false)),
      ),
    );
  }

  BoxDecoration _card({bool dim = false}) => BoxDecoration(
        color: Colors.white.withOpacity(dim ? 0.04 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: dim ? Colors.redAccent.withOpacity(0.4) : Colors.white24),
      );

  Widget _itemCard(Map<String, dynamic> it) {
    final code = '${it['code']}';
    final name = '${it['name']}';
    final cancelled = it['cancelled'] == true;
    final start = DateTime.parse('${it['startAt']}').toLocal();
    final link = kJoinLinkBase + code;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
      decoration: _card(dim: cancelled),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    color: cancelled ? Colors.white38 : _neon,
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                    decoration: cancelled ? TextDecoration.lineThrough : null,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (cancelled)
                TextButton.icon(
                  onPressed: () => _setCancelled(code, false),
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const TrText('Undo'),
                )
              else
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                  onPressed: () => _cancel(code),
                ),
            ],
          ),
          Text('${_fmt(start)}   |   $code', style: const TextStyle(color: Colors.white70, fontSize: 12)),
          if (cancelled)
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 4),
              child: TrText('Cancelled', style: TextStyle(color: Colors.redAccent)),
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    link,
                    style: const TextStyle(color: _linkBlue, fontSize: 12, decoration: TextDecoration.underline),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.copy_rounded, size: 20, color: _linkBlue),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: link));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: TrText('Link copied')));
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.share_rounded, color: _linkBlue),
                  onPressed: () => Share.share(joinInvite(name, code, _fmt(start))),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => TeachingRoomScreen(roomCode: code)),
                ),
                icon: const Icon(Icons.login_rounded, size: 18),
                label: const TrText('Enter the room'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _panel() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.6),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: const Border(top: BorderSide(color: Colors.white24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const TrText('Create a meeting room', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(
            controller: _name,
            style: const TextStyle(color: _neon, fontWeight: FontWeight.bold),
            decoration: InputDecoration(
              prefixText: '#',
              prefixStyle: const TextStyle(color: _neon),
              hintText: 'Math 9 - Trigonometry',
              hintStyle: const TextStyle(color: Colors.white38),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withOpacity(0.08),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.calendar_month_rounded, size: 18),
                  label: Text(_fmt(_start).split('  ').first),
                  onPressed: _busy ? null : _pickDate,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.access_time_rounded, size: 18),
                  label: Text(_fmt(_start).split('  ').last),
                  onPressed: _busy ? null : _pickTime,
                ),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.event_available_rounded),
                  label: const TrText('Schedule'),
                  onPressed: _busy ? null : _schedule,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  icon: _busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sensors_rounded),
                  label: const TrText('Online now'),
                  onPressed: _busy ? null : _goOnline,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const TrText('Meeting rooms'),
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: _items.isEmpty
                    ? const Center(child: TrText('No sessions yet', style: TextStyle(color: Colors.white54)))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        itemCount: _items.length,
                        itemBuilder: (context, i) => _itemCard(_items[i]),
                      ),
              ),
              _panel(),
            ],
          ),
        ),
      ),
    );
  }
}
