import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../widgets/tr_text.dart';

/// A slide (picture or one PDF page) the teacher puts over the picture of the room.
/// It is stored as one small picture in the room, so everybody sees the same slide.
class RoomSlides {
  static DocumentReference<Map<String, dynamic>> ref(String code) =>
      FirebaseFirestore.instance.collection('rooms').doc(code).collection('slide').doc('current');

  static Future<void> show(String code, Uint8List jpg, {int page = 1, int pages = 1}) async {
    final b = base64Encode(jpg);
    if (b.length > 900000) throw 'The picture is too big';
    await ref(code).set({'b': b, 'page': page, 'pages': pages, 't': FieldValue.serverTimestamp()});
  }

  static Future<void> clear(String code) => ref(code).delete();

  /// Turns any picture into a small JPEG (about 1280 pixels wide) that is light on data.
  static Future<Uint8List> toJpg(Uint8List bytes, {int quality = 70}) {
    return compute(_toJpgSync, <Object>[bytes, quality]);
  }
}

Uint8List _toJpgSync(List<Object> a) {
  final bytes = a[0] as Uint8List;
  final quality = a[1] as int;
  var im = img.decodeImage(bytes);
  if (im == null) throw 'This picture cannot be read';
  if (im.width > 1280) im = img.copyResize(im, width: 1280);
  return Uint8List.fromList(img.encodeJpg(im, quality: quality));
}

/// Shows the slide over the picture. The teacher also gets page arrows and a close button.
class SlideLayer extends StatefulWidget {
  final String code;
  final bool isHost;
  final bool canFlip;
  final void Function(int delta) onFlip;
  final VoidCallback onClose;

  const SlideLayer({
    super.key,
    required this.code,
    required this.isHost,
    required this.canFlip,
    required this.onFlip,
    required this.onClose,
  });

  @override
  State<SlideLayer> createState() => _SlideLayerState();
}

class _SlideLayerState extends State<SlideLayer> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _stream;
  String? _lastB;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _stream = RoomSlides.ref(widget.code).snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        final d = snap.data?.data();
        final b = d?['b'] as String?;
        if (b == null || b.isEmpty) return const SizedBox.shrink();
        if (b != _lastB) {
          _lastB = b;
          _bytes = base64Decode(b);
        }
        final page = (d?['page'] as num?)?.toInt() ?? 1;
        final pages = (d?['pages'] as num?)?.toInt() ?? 1;
        return Stack(
          children: [
            Positioned.fill(
              child: Container(
                color: Colors.black,
                child: Image.memory(_bytes!, fit: BoxFit.contain, gaplessPlayback: true),
              ),
            ),
            if (pages > 1)
              Positioned(
                right: 8,
                top: 30,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                  child: Text('$page/$pages', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                ),
              ),
            if (widget.isHost) ...[
              Positioned(
                right: 4,
                top: 0,
                child: IconButton(
                  tooltip: 'Remove slide',
                  icon: const Icon(Icons.close_rounded, color: Colors.white),
                  onPressed: widget.onClose,
                ),
              ),
              if (pages > 1 && widget.canFlip) ...[
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  child: IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 34),
                    onPressed: page > 1 ? () => widget.onFlip(-1) : null,
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 34),
                    onPressed: page < pages ? () => widget.onFlip(1) : null,
                  ),
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}
