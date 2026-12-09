import 'student_plan.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../screens/online/ai_class_screen.dart';

class ExamService {
  static const _chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String _code() {
    final r = Random.secure();
    return List.generate(6, (_) => _chars[r.nextInt(_chars.length)]).join();
  }

  static const _prompt =
      'Read this PDF of exam questions. Convert every question into a 4-option multiple-choice question. '
      'Keep the original language of the PDF. If the PDF has options and an answer key, use them. '
      'If a question has no options, write 3 plausible wrong options. If the correct answer is not given, choose the right one yourself. '
      'Reply ONLY with a JSON array. Each item: {"question": string, "options": [4 strings], "correct": index 0-3, "explanation": short string}.';

  static Future<List<Map<String, dynamic>>> extractFromPdf(Uint8List bytes) async {
    if (kGeminiKey.isEmpty) throw 'AI key is missing in this build.';
    final gate = await StudentPlan.consumeAi();
    if (gate != null) throw gate;
    var lastError = 'Unknown error';
    for (final model in kGeminiModels) {
      try {
        final uri = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent');
        final res = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json', 'x-goog-api-key': kGeminiKey},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {
                        'inline_data': {'mime_type': 'application/pdf', 'data': base64Encode(bytes)}
                      },
                      {'text': _prompt}
                    ]
                  }
                ],
                'generationConfig': {'responseMimeType': 'application/json'},
              }),
            )
            .timeout(const Duration(seconds: 120));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final cands = data['candidates'] as List?;
          if (cands == null || cands.isEmpty) {
            lastError = 'Empty reply from $model';
            continue;
          }
          final parts = cands[0]['content']['parts'] as List;
          final text = parts.map((p) => '${(p as Map)['text'] ?? ''}').join();
          final parsed = _parse(text);
          if (parsed.isNotEmpty) return parsed;
          lastError = 'No questions were found in this PDF.';
          continue;
        }
        lastError = 'HTTP ${res.statusCode} from $model';
      } catch (e) {
        lastError = '$e';
      }
    }
    throw lastError;
  }

  static List<Map<String, dynamic>> _parse(String raw) {
    var t = raw.trim();
    if (t.startsWith('```')) {
      t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*'), '').replaceFirst(RegExp(r'```\s*$'), '').trim();
    }
    dynamic d;
    try {
      d = jsonDecode(t);
    } catch (_) {
      return [];
    }
    if (d is Map) d = d['questions'];
    if (d is! List) return [];
    final out = <Map<String, dynamic>>[];
    for (final e in d) {
      if (e is! Map) continue;
      final q = '${e['question'] ?? ''}'.trim();
      final opts = (e['options'] is List) ? (e['options'] as List).map((x) => '$x'.trim()).toList() : <String>[];
      final c = e['correct'] is num ? (e['correct'] as num).toInt() : -1;
      if (q.isEmpty || opts.length != 4 || c < 0 || c > 3) continue;
      out.add({'question': q, 'options': opts, 'correct': c, 'explanation': '${e['explanation'] ?? ''}'.trim()});
    }
    return out;
  }

  static Future<String> publish({
    required String title,
    required List<Map<String, dynamic>> questions,
    required DateTime startAt,
    required int durationMin,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw 'Must be signed in.';
    final col = FirebaseFirestore.instance.collection('exams');
    for (var i = 0; i < 5; i++) {
      final code = _code();
      final ref = col.doc(code);
      if ((await ref.get()).exists) continue;
      await ref.set({
        'code': code,
        'teacherUid': uid,
        'title': title,
        'questions': questions,
        'startAt': Timestamp.fromDate(startAt.toUtc()),
        'durationMin': durationMin,
        'createdAt': FieldValue.serverTimestamp(),
      });
      return code;
    }
    throw 'Could not create a code, please try again.';
  }

  static Future<Map<String, dynamic>?> get(String code) async {
    final s = await FirebaseFirestore.instance.collection('exams').doc(code.trim().toUpperCase()).get();
    return s.exists ? s.data() : null;
  }

  static Future<void> saveResult(String code, int score, int total) async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      await FirebaseFirestore.instance
          .collection('exams')
          .doc(code)
          .collection('results')
          .doc(uid)
          .set({'score': score, 'total': total, 'at': FieldValue.serverTimestamp()});
    } catch (_) {}
  }
}
