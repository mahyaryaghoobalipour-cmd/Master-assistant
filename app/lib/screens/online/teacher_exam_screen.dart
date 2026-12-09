import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../logic/exam_service.dart';
import '../../widgets/app_background.dart';
import '../../widgets/tr_text.dart';

class TeacherExamScreen extends StatefulWidget {
  const TeacherExamScreen({super.key});

  @override
  State<TeacherExamScreen> createState() => _TeacherExamScreenState();
}

class _TeacherExamScreenState extends State<TeacherExamScreen> {
  final _title = TextEditingController();
  List<Map<String, dynamic>> _qs = [];
  DateTime _start = DateTime.now().add(const Duration(hours: 1));
  int _duration = 30;
  bool _busy = false;
  String? _error;
  String? _code;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _fmt(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}  ${_two(d.hour)}:${_two(d.minute)}';

  Future<void> _pick() async {
    setState(() => _error = null);
    FilePickerResult? res;
    try {
      res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['pdf'], withData: true);
    } catch (e) {
      setState(() => _error = '$e');
      return;
    }
    if (res == null || res.files.isEmpty) return;
    final f = res.files.first;
    final bytes = f.bytes;
    if (bytes == null) {
      setState(() => _error = 'Could not read this file.');
      return;
    }
    if (bytes.length > 15 * 1024 * 1024) {
      setState(() => _error = 'This PDF is too large (max 15 MB).');
      return;
    }
    setState(() => _busy = true);
    try {
      final qs = await ExamService.extractFromPdf(bytes);
      if (!mounted) return;
      setState(() {
        _qs = qs;
        _busy = false;
        if (_title.text.trim().isEmpty) {
          _title.text = f.name.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _busy = false;
        });
      }
    }
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (d != null) {
      setState(() => _start = DateTime(d.year, d.month, d.day, _start.hour, _start.minute));
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_start));
    if (t != null) {
      setState(() => _start = DateTime(_start.year, _start.month, _start.day, t.hour, t.minute));
    }
  }

  Future<void> _publish() async {
    if (_qs.isEmpty) return;
    final title = _title.text.trim().isEmpty ? 'Exam' : _title.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (FirebaseAuth.instance.currentUser == null) {
        await FirebaseAuth.instance.signInAnonymously();
      }
      final code = await ExamService.publish(
        title: title,
        questions: _qs,
        startAt: _start,
        durationMin: _duration,
      );
      if (mounted) {
        setState(() {
          _code = code;
          _busy = false;
        });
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

  BoxDecoration get _card => BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white24),
      );

  Widget _questionCard(int i) {
    final q = _qs[i];
    final opts = List<String>.from(q['options'] as List);
    final correct = (q['correct'] as num).toInt();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: _card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('${i + 1}. ${q['question']}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                onPressed: () => setState(() => _qs.removeAt(i)),
              ),
            ],
          ),
          for (var j = 0; j < opts.length; j++)
            InkWell(
              onTap: () => setState(() => q['correct'] = j),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(j == correct ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                        color: j == correct ? Colors.greenAccent : Colors.white38, size: 20),
                    const SizedBox(width: 8),
                    Expanded(child: Text(opts[j], style: const TextStyle(color: Colors.white70))),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _done() {
    final title = _title.text.trim().isEmpty ? 'Exam' : _title.text.trim();
    final invite = '$title\nExam code: $_code\nStarts: ${_fmt(_start)} ($_duration min)';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_rounded, color: Colors.greenAccent, size: 56),
            const SizedBox(height: 12),
            const TrText('Exam published', style: TextStyle(color: Colors.white, fontSize: 18)),
            const SizedBox(height: 16),
            SelectableText(_code!,
                style: const TextStyle(
                    color: Colors.amberAccent, fontSize: 34, fontWeight: FontWeight.bold, letterSpacing: 6)),
            const SizedBox(height: 8),
            Text(_fmt(_start), style: const TextStyle(color: Colors.white70)),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const TrText('Copy invite'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: invite));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: TrText('Invite copied')));
              },
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const TrText('Done')),
          ],
        ),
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
          title: const TrText('Create an exam from a PDF'),
        ),
        body: SafeArea(
          child: _code != null
              ? _done()
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    ElevatedButton.icon(
                      icon: const Icon(Icons.upload_file_rounded),
                      label: TrText(_qs.isEmpty ? 'Choose the PDF of questions' : 'Choose another PDF'),
                      onPressed: _busy ? null : _pick,
                    ),
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Column(
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 10),
                            TrText('Working on it...', style: TextStyle(color: Colors.white70)),
                          ],
                        ),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                      ),
                    if (_qs.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      TrText('${_qs.length} questions found. Tap an option to mark the correct answer.',
                          style: const TextStyle(color: Colors.white70)),
                      const SizedBox(height: 10),
                      for (var i = 0; i < _qs.length; i++) _questionCard(i),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _title,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          label: const TrText('Exam title'),
                          labelStyle: const TextStyle(color: Colors.white54),
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.08),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.calendar_month_rounded),
                              label: Text(_fmt(_start).split('  ').first),
                              onPressed: _pickDate,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.access_time_rounded),
                              label: Text(_fmt(_start).split('  ').last),
                              onPressed: _pickTime,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const TrText('Duration (minutes)', style: TextStyle(color: Colors.white70)),
                          const Spacer(),
                          DropdownButton<int>(
                            value: _duration,
                            dropdownColor: const Color(0xFF2B2340),
                            style: const TextStyle(color: Colors.white),
                            items: [15, 30, 45, 60, 90, 120]
                                .map((m) => DropdownMenuItem<int>(value: m, child: Text('$m')))
                                .toList(),
                            onChanged: (v) => setState(() => _duration = v ?? 30),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          onPressed: _busy ? null : _publish,
                          child: const TrText('Publish the exam'),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}
