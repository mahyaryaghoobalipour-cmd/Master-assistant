import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../widgets/tr_text.dart';

/// Files (PDF) the teacher sends to the room. Each file is cut into small parts
/// that are kept inside the room, so no extra service is needed.
class RoomFiles {
  static const int maxBytes = 8 * 1024 * 1024;
  static const int _chunk = 700000; // letters per part

  static CollectionReference<Map<String, dynamic>> _col(String code) =>
      FirebaseFirestore.instance.collection('rooms').doc(code).collection('files');

  static Stream<QuerySnapshot<Map<String, dynamic>>> watch(String code) =>
      _col(code).orderBy('t', descending: true).snapshots();

  static Future<void> send(
    String code,
    String name,
    Uint8List bytes, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (bytes.length > maxBytes) throw 'The file is bigger than 8 MB';
    final b = base64Encode(bytes);
    final id = DateTime.now().millisecondsSinceEpoch;
    final ref = _col(code).doc('$id');
    final n = (b.length / _chunk).ceil();
    for (var i = 0; i < n; i++) {
      await ref
          .collection('parts')
          .doc(i.toString().padLeft(4, '0'))
          .set({'d': b.substring(i * _chunk, min(b.length, (i + 1) * _chunk))});
      onProgress?.call(i + 1, n);
    }
    // the file appears for everybody only when all its parts are there
    await ref.set({
      'name': name,
      'size': bytes.length,
      'parts': n,
      't': id,
      'by': FirebaseAuth.instance.currentUser?.uid,
    });
  }

  /// Downloads the file into the phone and returns where it was saved.
  static Future<String> download(String code, String id, String name, int parts) async {
    final snap = await _col(code).doc(id).collection('parts').orderBy(FieldPath.documentId).get();
    if (snap.docs.length != parts) throw 'The file is not complete yet';
    final sb = StringBuffer();
    for (final d in snap.docs) {
      sb.write(d.data()['d'] as String);
    }
    final bytes = base64Decode(sb.toString());
    final dir = await getTemporaryDirectory();
    final safe = name.replaceAll(RegExp(r'[^\w\.\- ]'), '_');
    final f = File('${dir.path}/$safe');
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  /// Opens the file; if the phone has no PDF viewer it offers to share/save it.
  static Future<void> openOrShare(String path) async {
    final r = await OpenFilex.open(path);
    if (r.type != ResultType.done) {
      await Share.shareXFiles([XFile(path)]);
    }
  }

  static Future<void> remove(String code, String id) async {
    final ref = _col(code).doc(id);
    final parts = await ref.collection('parts').get();
    await ref.delete();
    for (final d in parts.docs) {
      await d.reference.delete();
    }
  }
}

/// A small line of text that runs once from right to left (like a news ticker) and then disappears.
class RoomTicker extends StatefulWidget {
  final String text;
  const RoomTicker(this.text, {super.key});

  @override
  State<RoomTicker> createState() => _RoomTickerState();
}

class _RoomTickerState extends State<RoomTicker> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(vsync: this, duration: const Duration(seconds: 16))
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) setState(() => _done = true);
      })
      ..forward();
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return const SizedBox.shrink();
    return Container(
      height: 22,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      decoration: BoxDecoration(color: Colors.white.withOpacity(0.06), borderRadius: BorderRadius.circular(8)),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final tw = widget.text.length * 7.0 + 20; // rough width of the text
          return ClipRect(
            child: AnimatedBuilder(
              animation: _ctl,
              builder: (context, child) => Transform.translate(
                offset: Offset(w - (w + tw) * _ctl.value, 0),
                child: child,
              ),
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 0,
                maxWidth: double.infinity,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.headset_rounded, size: 14, color: Colors.lightBlueAccent),
                    const SizedBox(width: 6),
                    TrText(widget.text, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
