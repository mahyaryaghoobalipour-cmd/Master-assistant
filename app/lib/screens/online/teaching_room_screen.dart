import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:livekit_client/livekit_client.dart' show VideoTrackRenderer;
import 'package:printing/printing.dart' show Printing;
import 'package:share_plus/share_plus.dart';

import '../../logic/join_link.dart';
import '../../logic/online_room_service.dart';
import '../../logic/room_files.dart';
import '../../logic/room_media.dart';
import '../../logic/room_slides.dart';
import '../../widgets/app_background.dart';
import '../../widgets/tr_text.dart';

const Color _neon = Color(0xFF39FF14);
const Color _blue = Color(0xFF4FC3F7);

/// Teaching room: viewers join and watch and ask for a turn to speak.
/// The teacher lets people speak from the waiting strip, can like, end a
/// turn or remove the current speaker, and keeps a blocked list with undo.
/// Voice and video: only the teacher and the person who has the floor send
/// sound and picture; everybody else just listens, so little data is used.
class TeachingRoomScreen extends StatefulWidget {
  final String roomCode;

  const TeachingRoomScreen({super.key, required this.roomCode});

  @override
  State<TeachingRoomScreen> createState() => _TeachingRoomScreenState();
}

class _TeachingRoomScreenState extends State<TeachingRoomScreen> {
  bool _infoOpen = false;
  late final RoomMedia _media;
  List<Uint8List>? _slidePages; // pages of the PDF the teacher is showing
  int _slideIndex = 0;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _filesStream = RoomFiles.watch(widget.roomCode);

  String get _code => widget.roomCode;

  static String _short(String uid) => uid.length > 5 ? uid.substring(0, 5) : uid;

  @override
  void initState() {
    super.initState();
    _media = RoomMedia(widget.roomCode);
    _media.addListener(_onMedia);
    _media.connect();
    OnlineRoomService.publishProfile(widget.roomCode);
  }

  void _onMedia() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _media.removeListener(_onMedia);
    _media.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: TrText(m)));
  }

  Future<void> _run(Future<dynamic> Function() f) async {
    try {
      await f();
    } catch (e) {
      _snack('$e');
    }
  }

  String _name(String uid, String? myUid, Map<String, dynamic> profiles) {
    if (uid == myUid) return 'You';
    final pr = profiles[uid];
    if (pr is Map) {
      final n = '${pr['n'] ?? ''}'.trim();
      if (n.isNotEmpty) return n;
    }
    return _short(uid);
  }

  /// Profile picture, or a round letter when there is no picture (saves data).
  Widget _avatar(String uid, Map<String, dynamic> profiles, {double r = 16}) {
    final pr = profiles[uid];
    final url = pr is Map ? '${pr['p'] ?? ''}' : '';
    final n = pr is Map ? '${pr['n'] ?? ''}' : '';
    final letter = n.isNotEmpty ? n.substring(0, 1).toUpperCase() : (uid.isNotEmpty ? uid.substring(0, 1).toUpperCase() : '?');
    return CircleAvatar(
      radius: r,
      backgroundColor: Colors.white24,
      backgroundImage: url.isNotEmpty ? NetworkImage(url) : null,
      onBackgroundImageError: url.isNotEmpty ? (_, __) {} : null,
      child: url.isEmpty ? Text(letter, style: TextStyle(color: Colors.white, fontSize: r * 0.9)) : null,
    );
  }

  Future<void> _admitAndGive(String uid, List<String?> slots) async {
    final idx = slots.indexOf(null);
    if (idx < 0) {
      _snack('No free seat');
      return;
    }
    await _run(() async {
      await OnlineRoomService.admitToSlot(_code, uid, idx);
      await OnlineRoomService.grantSpeakingPermission(_code, uid);
    });
  }

  Future<void> _confirmKick(String uid) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const TrText('Remove this person?'),
        content: const TrText(
            'Are you sure you want to remove this person from the class? They cannot join again unless you undo it from the Blocked list.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: const TrText('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(c).pop(true),
            child: const TrText('Remove', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok == true) await _run(() => OnlineRoomService.blockPlayer(_code, uid));
  }

  void _showBlocked(List<String> blocked) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.black,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const TrText('Blocked', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 8),
              if (blocked.isEmpty) const TrText('No one is blocked', style: TextStyle(color: Colors.white54)),
              for (final uid in blocked)
                ListTile(
                  title: Text(_short(uid), style: const TextStyle(color: Colors.white)),
                  trailing: TextButton.icon(
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: const TrText('Undo'),
                    onPressed: () {
                      Navigator.of(c).pop();
                      _run(() => OnlineRoomService.unblockPlayer(_code, uid));
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _ctl(IconData icon, String label, Color color, VoidCallback? onTap, {String? badge}) {
    final c = onTap == null ? Colors.white24 : color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: c.withOpacity(0.18),
                border: Border.all(color: c, width: 1.5),
              ),
              child: Icon(icon, color: c, size: 22),
            ),
            const SizedBox(height: 4),
            TrText(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
            if (badge != null) Text(badge, style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
  }

  Widget _infoBar(String roomName, int viewers, bool isHost, List<String> blocked) {
    final link = kJoinLinkBase + _code;
    final shownName = roomName.isEmpty ? _code : roomName;
    return Column(
      children: [
        InkWell(
          onTap: () => setState(() => _infoOpen = !_infoOpen),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    shownName,
                    style: const TextStyle(color: _neon, fontWeight: FontWeight.bold, fontSize: 16),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.visibility_rounded, color: Colors.white54, size: 16),
                const SizedBox(width: 4),
                Text('$viewers', style: const TextStyle(color: Colors.white54)),
                const SizedBox(width: 8),
                Icon(_infoOpen ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: Colors.white70),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          child: !_infoOpen
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          InkWell(
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: _code));
                              _snack('Room code copied');
                            },
                            child: Text(
                              _code,
                              style: const TextStyle(
                                  color: Colors.white, fontWeight: FontWeight.bold, letterSpacing: 4, fontSize: 18),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy code',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                            icon: const Icon(Icons.copy_rounded, size: 20, color: Colors.white70),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: _code));
                              _snack('Room code copied');
                            },
                          ),
                          const Spacer(),
                          if (isHost)
                            TextButton.icon(
                              onPressed: () => _showBlocked(blocked),
                              icon: const Icon(Icons.block_rounded, size: 18, color: Colors.orangeAccent),
                              label: TrText('Blocked (${blocked.length})',
                                  style: const TextStyle(color: Colors.orangeAccent)),
                            ),
                          TextButton(
                            onPressed: () async {
                              await OnlineRoomService.leaveRoom(_code);
                              if (mounted) Navigator.of(context).pop();
                            },
                            child: const TrText('Leave', style: TextStyle(color: Colors.redAccent)),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              link,
                              style: const TextStyle(color: _blue, fontSize: 12, decoration: TextDecoration.underline),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.copy_rounded, size: 20, color: _blue),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: link));
                              _snack('Link copied');
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.share_rounded, color: _blue),
                            onPressed: () => Share.share(joinInvite(shownName, _code)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  /// The big picture: the person who has the floor, otherwise the teacher.
  /// The teacher's own picture stays in the corner while a student speaks.
  Widget _stage(String? floorUid, String? hostUid, String? myUid, bool withVideo, Map<String, dynamic> profiles, int videoHeight) {
    final stageUid = floorUid ?? hostUid;
    final p = stageUid == null ? null : _media.participantFor(stageUid);
    final video = withVideo ? RoomMedia.videoOf(p) : null;
    final talking = p != null && p.isSpeaking;
    final cornerVideo = (withVideo && floorUid != null && hostUid != null && floorUid != hostUid)
        ? RoomMedia.videoOf(_media.participantFor(hostUid))
        : null;
    final who = stageUid == null ? '' : _name(stageUid, myUid, profiles);
    return AspectRatio(
      aspectRatio: 4 / 3,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: talking ? Colors.greenAccent : Colors.white24, width: talking ? 2 : 1),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: video != null
                  ? VideoTrackRenderer(video)
                  : Center(
                      child: stageUid == null
                          ? const TrText('No one is speaking', style: TextStyle(color: Colors.white54))
                          : _avatar(stageUid, profiles, r: 38),
                    ),
            ),
            Positioned.fill(
              child: SlideLayer(
                code: _code,
                isHost: myUid != null && myUid == hostUid,
                canFlip: _slidePages != null,
                onFlip: _slideGo,
                onClose: _slideRemove,
              ),
            ),
            if (stageUid != null)
              Positioned(
                left: 10,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(floorUid != null ? Icons.mic_rounded : Icons.school_rounded,
                          size: 14, color: floorUid != null ? Colors.greenAccent : Colors.amberAccent),
                      const SizedBox(width: 5),
                      Text(who, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(width: 5),
                      TrText(floorUid != null ? 'has the floor' : 'Teacher',
                          style: const TextStyle(color: Colors.white60, fontSize: 11)),
                    ],
                  ),
                ),
              ),
            if (cornerVideo != null)
              Positioned(
                right: 8,
                bottom: 8,
                width: 84,
                height: 64,
                child: ClipRRect(borderRadius: BorderRadius.circular(8), child: VideoTrackRenderer(cornerVideo)),
              ),
            if (withVideo)
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                  child: Text('${videoHeight}p', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
              ),
            Positioned(
              right: 8,
              top: 8,
              child: _media.connecting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : (_media.error != null
                      ? GestureDetector(
                          onTap: () => _snack('Voice and video problem: ${_media.error}'),
                          child: const Icon(Icons.error_outline_rounded, color: Colors.amberAccent),
                        )
                      : const SizedBox.shrink()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _likeBtn(String? floorUid, String? myUid, int count, bool iLiked) {
    final can = floorUid != null && floorUid != myUid;
    return _ctl(
      iLiked ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
      'Like',
      Colors.lightBlueAccent,
      can ? () => _run(() => OnlineRoomService.likeSpeaker(_code)) : null,
      badge: count > 0 ? '$count' : null,
    );
  }

  Widget _micBtn() => _ctl(
        _media.userMic ? Icons.mic_rounded : Icons.mic_off_rounded,
        'Mic',
        _media.userMic ? Colors.greenAccent : Colors.redAccent,
        () => _media.toggleMic(),
      );

  Widget _camBtn() => _ctl(
        _media.userCam ? Icons.videocam_rounded : Icons.videocam_off_rounded,
        'Camera',
        _media.userCam ? Colors.greenAccent : Colors.redAccent,
        () => _media.toggleCam(),
      );

  Widget _hostControls(String? floorUid, String? myUid, int likeCount, bool iLiked, bool withVideo, int videoHeight) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            _likeBtn(floorUid, myUid, likeCount, iLiked),
            _micBtn(),
            if (withVideo) _camBtn(),
            if (withVideo)
              _ctl(Icons.high_quality_rounded, 'Quality', Colors.lightBlueAccent, () => _showQuality(videoHeight),
                  badge: '${videoHeight}p'),
            if (withVideo) _ctl(Icons.cameraswitch_rounded, 'Flip', Colors.lightBlueAccent, () => _media.flipCamera()),
            _ctl(Icons.add_photo_alternate_rounded, 'Slide', Colors.purpleAccent, _showSlideMenu),
            _ctl(Icons.stop_circle_rounded, 'End turn', Colors.amberAccent,
                floorUid == null ? null : () => _run(() => OnlineRoomService.revokeSpeakingPermission(_code))),
            _ctl(Icons.person_remove_rounded, 'Kick', Colors.redAccent,
                floorUid == null ? null : () => _confirmKick(floorUid)),
          ],
        ),
      ),
    );
  }

  Widget _turnArea(String? myUid, bool iAmInASlot, int pos, bool iHaveFloor) {
    if (iHaveFloor) {
      return const TrText('You have the floor - go ahead', style: TextStyle(color: Colors.greenAccent));
    }
    if (myUid == null || iAmInASlot) return const SizedBox.shrink();
    if (pos == -1) {
      return ElevatedButton.icon(
        icon: const Icon(Icons.front_hand_rounded),
        label: const TrText('Request to Speak'),
        onPressed: () => _run(() => OnlineRoomService.requestSpeakingTurn(_code)),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TrText('You are #${pos + 1} in the queue', style: const TextStyle(color: Colors.amberAccent)),
        TextButton(
          onPressed: () => _run(() => OnlineRoomService.cancelSpeakingRequest(_code)),
          child: const TrText('Cancel request'),
        ),
      ],
    );
  }

  Widget _viewerControls(String? myUid, bool iAmInASlot, int pos, bool iHaveFloor, String? floorUid, int likeCount,
      bool iLiked, bool withVideo) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Row(
        children: [
          Expanded(child: Center(child: _turnArea(myUid, iAmInASlot, pos, iHaveFloor))),
          if (iHaveFloor) ...[
            _micBtn(),
            if (withVideo) _camBtn(),
            _ctl(Icons.check_circle_rounded, 'Done', Colors.amberAccent,
                () => _run(() => OnlineRoomService.revokeSpeakingPermission(_code))),
          ],
          _likeBtn(floorUid, myUid, likeCount, iLiked),
        ],
      ),
    );
  }

  Widget _queueStrip(List<String> queue, List<String?> slots, String? myUid, Map<String, dynamic> profiles) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TrText('Waiting to speak (${queue.length}) - tap to let them speak',
              style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ),
        SizedBox(
          height: 66,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: queue.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) => InkWell(
              onTap: () => _admitAndGive(queue[i], slots),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 76,
                decoration: BoxDecoration(
                  color: Colors.amberAccent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.amberAccent),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _avatar(queue[i], profiles, r: 14),
                    const SizedBox(height: 2),
                    Text('${i + 1}. ${_name(queue[i], myUid, profiles)}',
                        style: const TextStyle(color: Colors.white70, fontSize: 10),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _cell({
    required Widget top,
    required String label,
    Color border = Colors.white24,
    double borderWidth = 1,
    Color? fill,
    VoidCallback? onTap,
    Widget? bottom,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: fill ?? Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border, width: borderWidth),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            top,
            const SizedBox(height: 3),
            Text(label,
                style: const TextStyle(color: Colors.white70, fontSize: 10), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (bottom != null) bottom,
          ],
        ),
      ),
    );
  }

  /// The table: waiting people first, then the seats in use, then the people
  /// who already spoke (with their thumbs up), then the empty seats.
  Widget _grid(
    List<String?> slots,
    List<String> queue,
    String? floorUid,
    String? myUid,
    String? hostUid,
    bool isHost,
    Map<String, dynamic> profiles,
    List<String> spokeLog,
    Map<String, dynamic> likes,
  ) {
    final cells = <Widget>[];

    for (var gi = 0; gi < queue.length; gi++) {
      final q = queue[gi];
      cells.add(_cell(
        top: Stack(
          clipBehavior: Clip.none,
          children: [
            _avatar(q, profiles, r: 16),
            const Positioned(right: -6, top: -6, child: Icon(Icons.pan_tool, color: Colors.orangeAccent, size: 14)),
          ],
        ),
        label: '${gi + 1}. ${_name(q, myUid, profiles)}',
        border: Colors.orangeAccent,
        borderWidth: 2,
        fill: Colors.orangeAccent.withOpacity(0.18),
        onTap: isHost ? () => _admitAndGive(q, slots) : null,
      ));
    }

    for (var index = 0; index < slots.length; index++) {
      final uid = slots[index];
      if (uid == null) continue;
      final hasFloor = uid == floorUid;
      cells.add(_cell(
        top: _avatar(uid, profiles, r: 16),
        label: '${index + 1}. ${_name(uid, myUid, profiles)}',
        border: hasFloor ? Colors.greenAccent : Colors.white24,
        borderWidth: hasFloor ? 2 : 1,
        bottom: hasFloor ? const Icon(Icons.mic_rounded, color: Colors.greenAccent, size: 12) : null,
        onTap: isHost ? () => _showSlotActions(index, uid) : null,
      ));
    }

    for (final uid in spokeLog) {
      if (slots.contains(uid) || queue.contains(uid)) continue;
      final likers = List<String>.from(likes[uid] as List? ?? []);
      final teacherLiked = hostUid != null && likers.contains(hostUid);
      cells.add(_cell(
        top: _avatar(uid, profiles, r: 16),
        label: _name(uid, myUid, profiles),
        fill: Colors.white.withOpacity(0.04),
        bottom: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.thumb_up_rounded, size: 11, color: Colors.lightBlueAccent),
            const SizedBox(width: 2),
            Text('${likers.length}', style: const TextStyle(color: Colors.lightBlueAccent, fontSize: 11)),
            if (teacherLiked) ...[
              const SizedBox(width: 3),
              const Icon(Icons.school_rounded, size: 11, color: Colors.amberAccent),
            ],
          ],
        ),
      ));
    }

    for (var index = 0; index < slots.length; index++) {
      if (slots[index] != null) continue;
      cells.add(_cell(
        top: Text('${index + 1}', style: const TextStyle(color: Colors.white24, fontWeight: FontWeight.bold, fontSize: 16)),
        label: '',
        fill: Colors.white.withOpacity(0.03),
        bottom: (isHost && queue.isNotEmpty) ? const Icon(Icons.add_circle_outline, color: Colors.white38, size: 16) : null,
        onTap: (isHost && queue.isNotEmpty) ? () => _showAdmitPicker(index, queue) : null,
      ));
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: GridView.count(
        physics: const AlwaysScrollableScrollPhysics(),
        crossAxisCount: 4,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 0.8,
        children: cells,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const TrText('Mask Psychology Academy'),
        ),
        body: SafeArea(
          child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: OnlineRoomService.watchRoom(_code),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: TrText('Error: ${snapshot.error}', style: const TextStyle(color: Colors.redAccent)),
                );
              }
              if (!snapshot.hasData || !snapshot.data!.exists) {
                return const Center(child: CircularProgressIndicator());
              }
              final data = snapshot.data!.data()!;
              final viewers = List<String>.from(data['playerUids'] as List? ?? []);
              final queue = List<String>.from(data['speakingQueue'] as List? ?? []);
              final slots = List<String?>.from(data['activeSlots'] as List? ?? []);
              final blocked = List<String>.from(data['blockedUids'] as List? ?? []);
              final hostUid = data['hostUid'] as String?;
              final isHost = myUid != null && myUid == hostUid;
              final floorUid = data['speakingPermissionUid'] as String?;
              final withVideo = data['withVideo'] as bool? ?? false;
              final roomName = data['roomName'] as String? ?? '';
              final videoHeight = (data['videoHeight'] as num?)?.toInt() ?? 360;
              final profiles = Map<String, dynamic>.from(data['profiles'] as Map? ?? {});
              final spokeLog = List<String>.from(data['spokeLog'] as List? ?? []);
              final likes = Map<String, dynamic>.from(data['speakingLikes'] as Map? ?? {});

              if (myUid != null && !isHost && blocked.contains(myUid)) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const TrText('You were removed from this class by the teacher.',
                            style: TextStyle(color: Colors.redAccent, fontSize: 16)),
                        const SizedBox(height: 12),
                        TextButton(onPressed: () => Navigator.of(context).pop(), child: const TrText('Back')),
                      ],
                    ),
                  ),
                );
              }

              final myQueuePosition = myUid != null ? queue.indexOf(myUid) : -1;
              final iAmInASlot = myUid != null && slots.contains(myUid);
              final iHaveFloor = myUid != null && myUid == floorUid;
              final floorLikers = floorUid == null ? <String>[] : List<String>.from(likes[floorUid] as List? ?? []);
              final iLiked = myUid != null && floorLikers.contains(myUid);

              final canSend = isHost || iHaveFloor;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _media.applyRole(allowed: canSend, video: withVideo, height: videoHeight);
              });

              return Column(
                children: [
                  _infoBar(roomName, viewers.length, isHost, blocked),
                  _stage(floorUid, hostUid, myUid, withVideo, profiles, videoHeight),
                  const RoomTicker('For better sound, use headphones or a hands-free.'),
                  _filesBar(isHost),
                  isHost
                      ? _hostControls(floorUid, myUid, floorLikers.length, iLiked, withVideo, videoHeight)
                      : _viewerControls(myUid, iAmInASlot, myQueuePosition, iHaveFloor, floorUid, floorLikers.length,
                          iLiked, withVideo),
                  if (isHost && queue.isNotEmpty) _queueStrip(queue, slots, myUid, profiles),
                  Expanded(child: _grid(slots, queue, floorUid, myUid, hostUid, isHost, profiles, spokeLog, likes)),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // ---- slides -------------------------------------------------------

  void _showSlideMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.black,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.image_rounded, color: Colors.purpleAccent),
              title: const TrText('Show a picture', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(c).pop();
                _pickSlideImage();
              },
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.purpleAccent),
              title: const TrText('Show a PDF', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(c).pop();
                _pickSlidePdf();
              },
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded, color: Colors.purpleAccent),
              title: const TrText('Send a PDF file to everyone', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(c).pop();
                _sendFile();
              },
            ),
            ListTile(
              leading: const Icon(Icons.close_rounded, color: Colors.redAccent),
              title: const TrText('Remove the slide', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.of(c).pop();
                _slideRemove();
              },
            ),
          ],
        ),
      ),
    );
  }

  // ---- files the teacher sends ---------------------------------------

  Future<void> _sendFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        withData: true,
      );
      final f = res?.files.single;
      final bytes = f?.bytes;
      if (f == null || bytes == null) return;
      _snack('Sending the file...');
      await RoomFiles.send(_code, f.name, bytes);
      _snack('The file was sent to everyone');
    } catch (e) {
      _snack('File problem: $e');
    }
  }

  Future<void> _downloadFile(String id, String name, int parts) async {
    try {
      _snack('Downloading...');
      final path = await RoomFiles.download(_code, id, name, parts);
      await RoomFiles.openOrShare(path);
    } catch (e) {
      _snack('File problem: $e');
    }
  }

  Widget _filesBar(bool isHost) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _filesStream,
      builder: (context, snap) {
        final docs = snap.data?.docs ?? const [];
        if (docs.isEmpty) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: TextButton.icon(
              onPressed: () => _showFiles(docs, isHost),
              icon: const Icon(Icons.attach_file_rounded, size: 18, color: Colors.lightBlueAccent),
              label: Text('Files (${docs.length})', style: const TextStyle(color: Colors.lightBlueAccent)),
            ),
          ),
        );
      },
    );
  }

  void _showFiles(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, bool isHost) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.black,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final d in docs)
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.redAccent),
                title: Text('${d.data()['name'] ?? 'file'}', style: const TextStyle(color: Colors.white)),
                subtitle: Text('${(((d.data()['size'] as num?) ?? 0) / 1048576).toStringAsFixed(1)} MB',
                    style: const TextStyle(color: Colors.white54)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.download_rounded, color: Colors.lightBlueAccent),
                    if (isHost)
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                        onPressed: () {
                          Navigator.of(c).pop();
                          RoomFiles.remove(_code, d.id).catchError((e) => _snack('File problem: $e'));
                        },
                      ),
                  ],
                ),
                onTap: () {
                  Navigator.of(c).pop();
                  _downloadFile(d.id, '${d.data()['name'] ?? 'file.pdf'}', (d.data()['parts'] as num?)?.toInt() ?? 0);
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickSlideImage() async {
    try {
      final res = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
      final bytes = res?.files.single.bytes;
      if (bytes == null) return;
      _snack('Preparing the picture...');
      var jpg = await RoomSlides.toJpg(bytes);
      if (jpg.length > 600000) jpg = await RoomSlides.toJpg(bytes, quality: 40);
      _slidePages = null;
      await RoomSlides.show(_code, jpg);
    } catch (e) {
      _snack('Slide problem: $e');
    }
  }

  Future<void> _pickSlidePdf() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        withData: true,
      );
      final bytes = res?.files.single.bytes;
      if (bytes == null) return;
      _snack('Preparing the PDF...');
      final pages = <Uint8List>[];
      await for (final r in Printing.raster(bytes, dpi: 110)) {
        var jpg = await RoomSlides.toJpg(await r.toPng());
        if (jpg.length > 600000) jpg = await RoomSlides.toJpg(await r.toPng(), quality: 40);
        pages.add(jpg);
        if (pages.length >= 40) break;
      }
      if (pages.isEmpty) throw 'The PDF has no pages';
      _slidePages = pages;
      _slideIndex = 0;
      await RoomSlides.show(_code, pages[0], page: 1, pages: pages.length);
    } catch (e) {
      _snack('Slide problem: $e');
    }
  }

  Future<void> _slideGo(int delta) async {
    final pages = _slidePages;
    if (pages == null) return;
    final i = (_slideIndex + delta).clamp(0, pages.length - 1);
    if (i == _slideIndex) return;
    _slideIndex = i;
    try {
      await RoomSlides.show(_code, pages[i], page: i + 1, pages: pages.length);
    } catch (e) {
      _snack('Slide problem: $e');
    }
  }

  Future<void> _slideRemove() async {
    _slidePages = null;
    try {
      await RoomSlides.clear(_code);
    } catch (e) {
      _snack('Slide problem: $e');
    }
  }

  /// The teacher chooses the picture quality; everybody gets exactly that quality.
  void _showQuality(int current) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.black,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const TrText('Picture quality for everyone',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
              const SizedBox(height: 4),
              const TrText('Everyone receives the quality you choose. Higher quality uses much more data.',
                  style: TextStyle(color: Colors.white54, fontSize: 12), textAlign: TextAlign.center),
              const SizedBox(height: 8),
              for (final q in kVideoQualities)
                ListTile(
                  dense: true,
                  leading: Icon(q.height == current ? Icons.radio_button_checked : Icons.radio_button_off,
                      color: q.height == current ? Colors.lightBlueAccent : Colors.white38),
                  title: Text('${q.height}p', style: const TextStyle(color: Colors.white)),
                  subtitle: TrText('Up to about ${q.mbPerHour} MB per hour for each listener',
                      style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  onTap: () {
                    Navigator.of(c).pop();
                    _run(() => OnlineRoomService.setVideoQuality(_code, q.height));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAdmitPicker(int slotIndex, List<String> queue) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const TrText('Admit from queue'),
        content: SizedBox(
          width: double.minPositive,
          child: ListView(
            shrinkWrap: true,
            children: queue
                .asMap()
                .entries
                .map(
                  (e) => ListTile(
                    leading: CircleAvatar(child: Text('${e.key + 1}')),
                    title: Text(_short(e.value)),
                    onTap: () {
                      OnlineRoomService.admitToSlot(_code, e.value, slotIndex);
                      Navigator.of(context).pop();
                    },
                  ),
                )
                .toList(),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const TrText('Cancel'))],
      ),
    );
  }

  void _showSlotActions(int slotIndex, String uid) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_short(uid)),
        content: const TrText('What would you like to do?'),
        actions: [
          TextButton(
            onPressed: () {
              OnlineRoomService.grantSpeakingPermission(_code, uid);
              Navigator.of(context).pop();
            },
            child: const TrText('Give the floor'),
          ),
          TextButton(
            onPressed: () {
              OnlineRoomService.removeFromSlot(_code, slotIndex);
              Navigator.of(context).pop();
            },
            child: const TrText('Remove from slot'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              _confirmKick(uid);
            },
            child: const TrText('Kick from room', style: TextStyle(color: Colors.redAccent)),
          ),
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const TrText('Cancel')),
        ],
      ),
    );
  }
}
