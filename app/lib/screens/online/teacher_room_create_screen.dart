import 'dart:async';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../logic/online_room_service.dart';
import '../../logic/plan_service.dart';
import '../../widgets/app_background.dart';
import '../../widgets/tr_text.dart';
import 'teaching_room_screen.dart';

class TeacherRoomCreateScreen extends StatefulWidget {
  const TeacherRoomCreateScreen({super.key});

  @override
  State<TeacherRoomCreateScreen> createState() => _TeacherRoomCreateScreenState();
}

class _TeacherRoomCreateScreenState extends State<TeacherRoomCreateScreen> {
  late final TextEditingController _name;
  bool _private = true;
  bool _video = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: 'Class-${100 + Random().nextInt(900)}');
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  static String _friendly(Object e) {
    final m = e.toString().toLowerCase();
    const netWords = [
      'network', 'socket', 'timeout', 'timed out', 'unavailable', 'host lookup',
      'connection', 'deadline', 'unreachable', 'handshake', 'internal'
    ];
    if (e is TimeoutException || netWords.any(m.contains)) {
      return 'Check your internet connection. You may need a VPN.';
    }
    final raw = e.toString();
    return raw.length > 90 ? 'Could not create the room. Please try again.' : raw;
  }

  static String _hashtag(String raw) {
    var t = raw.trim().replaceAll(RegExp(r'\s+'), '_').replaceAll('#', '');
    if (t.isEmpty) t = 'Class';
    return '#$t';
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (FirebaseAuth.instance.currentUser == null) {
        await FirebaseAuth.instance.signInAnonymously().timeout(const Duration(seconds: 20));
      }
      final code = await OnlineRoomService.createTeachingRoom(
        isPrivate: _private,
        withVideo: _video,
        roomName: _hashtag(_name.text),
        entitlementId: await PlanService.pickEntitlementId(context),
      ).timeout(const Duration(seconds: 25));
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => TeachingRoomScreen(roomCode: code)),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = _friendly(e);
          _busy = false;
        });
      }
    }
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
          title: const TrText('Create a meeting room'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const TrText('Room name', style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 8),
              TextField(
                controller: _name,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  prefixText: '#',
                  prefixStyle: const TextStyle(color: Colors.amberAccent),
                  hintText: 'Math 9 - Trigonometry',
                  hintStyle: const TextStyle(color: Colors.white38),
                  filled: true,
                  fillColor: Colors.white.withOpacity(0.08),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                value: _private,
                onChanged: (v) => setState(() => _private = v),
                title: const TrText('Private room (join by code only)', style: TextStyle(color: Colors.white)),
              ),
              SwitchListTile(
                value: _video,
                onChanged: (v) => setState(() => _video = v),
                title: const TrText('With video', style: TextStyle(color: Colors.white)),
              ),
              const SizedBox(height: 12),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TrText(_error!, style: const TextStyle(color: Colors.redAccent)),
                ),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _busy ? null : _create,
                  child: _busy
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                      : const TrText('Create and enter the room'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
