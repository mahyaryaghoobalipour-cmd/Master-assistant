import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

/// The token server (a small Vercel project). It checks the Firebase sign-in
/// and answers with the voice/video address and a ticket for this room.
const String kRoomTokenUrl = 'https://lernova-token.vercel.app/api/token';

/// One picture quality the teacher can choose for the whole room.
class VideoQuality {
  final int height;
  final int width;
  final int kbps; // highest sending speed, in kilobits per second
  final int fps;
  const VideoQuality(this.height, this.width, this.kbps, this.fps);

  /// Rough data a listener downloads per hour (video only).
  int get mbPerHour => (kbps * 0.45).round();
}

const List<VideoQuality> kVideoQualities = [
  VideoQuality(144, 256, 120, 15),
  VideoQuality(240, 426, 250, 15),
  VideoQuality(360, 640, 500, 20),
  VideoQuality(480, 854, 800, 24),
  VideoQuality(720, 1280, 1700, 30),
  VideoQuality(1080, 1920, 3500, 30),
];

VideoQuality videoQualityFor(int height) {
  for (final q in kVideoQualities) {
    if (q.height == height) return q;
  }
  return kVideoQualities[2];
}

/// Voice and video for one teaching room.
///
/// Everybody connects as a listener and receives the voice and picture of
/// the person who is speaking. Only the teacher and the one person who has
/// the floor send anything, and they send at the picture quality the teacher chose.
class RoomMedia extends ChangeNotifier {
  final String roomCode;
  RoomMedia(this.roomCode);

  Room? _room;
  bool connecting = false;
  String? error;
  bool _disposed = false;
  bool _applying = false;

  bool _allowed = false;
  bool _videoRoom = false;
  int _height = 360;
  int _cameraHeight = 0; // quality of the picture being sent now (0 = none)
  bool _front = true; // which camera: front or back
  bool userMic = true;
  bool userCam = true;
  int maxHeight = 720;
  bool _isHost = false;
  Timer? _beat;

  bool get connected => _room != null;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> connect() async {
    if (_room != null || connecting || _disposed) return;
    connecting = true;
    error = null;
    _safeNotify();
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw 'Not signed in';
      final idToken = await user.getIdToken();
      final res = await http
          .post(
            Uri.parse(kRoomTokenUrl),
            headers: {
              'Authorization': 'Bearer $idToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'roomCode': roomCode}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) throw 'Token error ${res.statusCode}';
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      maxHeight = (data['maxHeight'] as num?)?.toInt() ?? maxHeight;
      _isHost = data['isHost'] == true;
      final room = Room();
      room.addListener(_safeNotify);
      await room.connect(data['url'] as String, data['token'] as String);
      if (_disposed) {
        await room.disconnect();
        room.dispose();
        return;
      }
      _room = room;
      _startBeat();
      try {
        await Hardware.instance.setSpeakerphoneOn(true);
      } catch (_) {}
      connecting = false;
      _safeNotify();
      await _applyPublishing();
    } catch (e) {
      error = '$e';
    } finally {
      connecting = false;
      _safeNotify();
    }
  }

  /// Called whenever the room changes: [allowed] is true for the teacher and
  /// for the person who has the floor; [height] is the quality the teacher chose.
  void _startBeat() {
    _beat?.cancel();
    if (!_isHost) return;
    _beat = Timer.periodic(const Duration(seconds: 60), (t) async {
      if (_disposed || _room == null) {
        t.cancel();
        return;
      }
      try {
        final user = FirebaseAuth.instance.currentUser;
        if (user == null) return;
        final idToken = await user.getIdToken();
        final res = await http
            .post(
              Uri.parse('https://lernova-token.vercel.app/api/heartbeat'),
              headers: {
                'Authorization': 'Bearer $idToken',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({'roomCode': roomCode}),
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 200) {
          final d = jsonDecode(res.body) as Map<String, dynamic>;
          if (d['end'] == true) {
            t.cancel();
            error = 'Your hours for this room are over.';
            _safeNotify();
            await _room?.disconnect();
          }
        }
      } catch (_) {}
    });
  }

  void applyRole({required bool allowed, required bool video, required int height}) {
    if (height > maxHeight) height = maxHeight;
    if (_allowed == allowed && _videoRoom == video && _height == height) return;
    if (allowed && !_allowed) {
      userMic = true;
      userCam = true;
    }
    _allowed = allowed;
    _videoRoom = video;
    _height = height;
    _applyPublishing();
  }

  Future<void> toggleMic() async {
    userMic = !userMic;
    _safeNotify();
    await _applyPublishing();
  }

  Future<void> toggleCam() async {
    userCam = !userCam;
    _safeNotify();
    await _applyPublishing();
  }

  bool get frontCamera => _front;

  /// Switches between the front and the back camera.
  Future<void> flipCamera() async {
    _front = !_front;
    _cameraHeight = -1; // forces the picture to restart with the other camera
    _safeNotify();
    await _applyPublishing();
  }

  CameraCaptureOptions _captureFor(VideoQuality q) {
    return CameraCaptureOptions(
      cameraPosition: _front ? CameraPosition.front : CameraPosition.back,
      maxFrameRate: q.fps.toDouble(),
      params: VideoParameters(
        dimensions: VideoDimensions(q.width, q.height),
        encoding: VideoEncoding(maxBitrate: q.kbps * 1000, maxFramerate: q.fps),
      ),
    );
  }

  Future<void> _stopCamera(LocalParticipant lp) async {
    for (final pub in List.of(lp.videoTrackPublications)) {
      final t = pub.track;
      await lp.removePublishedTrack(pub.sid);
      if (t != null) await t.stop();
    }
    _cameraHeight = 0;
  }

  /// Sends the camera at the chosen quality, or stops it.
  Future<void> _syncCamera(LocalParticipant lp, bool cam, int h) async {
    final sending = lp.videoTrackPublications.isNotEmpty;
    if (!cam) {
      if (sending) await _stopCamera(lp);
      _cameraHeight = 0;
      return;
    }
    if (sending && _cameraHeight == h) return;
    if (sending) await _stopCamera(lp);
    final q = videoQualityFor(h);
    final track = await LocalVideoTrack.createCameraTrack(_captureFor(q));
    await lp.publishVideoTrack(
      track,
      publishOptions: VideoPublishOptions(
        simulcast: false,
        videoEncoding: VideoEncoding(maxBitrate: q.kbps * 1000, maxFramerate: q.fps),
      ),
    );
    _cameraHeight = h;
  }

  Future<void> _applyPublishing() async {
    if (_applying) return;
    _applying = true;
    try {
      while (!_disposed) {
        final lp = _room?.localParticipant;
        if (lp == null) break;
        final mic = _allowed && userMic;
        final cam = _allowed && _videoRoom && userCam;
        final h = _height;
        if (mic) await Permission.microphone.request();
        if (cam) await Permission.camera.request();
        await lp.setMicrophoneEnabled(mic);
        await _syncCamera(lp, cam, h);
        final again = mic != (_allowed && userMic) ||
            cam != (_allowed && _videoRoom && userCam) ||
            h != _height;
        if (!again) break;
      }
      error = null;
    } catch (e) {
      error = '$e';
    } finally {
      _applying = false;
    }
    _safeNotify();
  }

  /// The person in the room whose Firebase id is [uid] (you included).
  Participant? participantFor(String uid) {
    final r = _room;
    if (r == null) return null;
    final lp = r.localParticipant;
    if (lp != null && lp.identity == uid) return lp;
    for (final p in r.remoteParticipants.values) {
      if (p.identity == uid) return p;
    }
    return null;
  }

  /// The picture of a person, or null when the camera is off.
  static VideoTrack? videoOf(Participant? p) {
    if (p == null) return null;
    for (final pub in p.videoTrackPublications) {
      final t = pub.track;
      if (!pub.muted && t is VideoTrack) return t;
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    final r = _room;
    _room = null;
    if (r != null) {
      r.removeListener(_safeNotify);
      r.disconnect();
      r.dispose();
    }
    super.dispose();
  }
}
