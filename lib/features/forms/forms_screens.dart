import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:path_provider/path_provider.dart';
import '../../core/app_colors.dart';
import '../../core/export_service.dart';
import '../visits/visit_models.dart' show newId;
import 'form_repo.dart';
import 'xlsform.dart';

String _safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_');

// ============================ قائمة النماذج ============================
class FormsScreen extends StatefulWidget {
  const FormsScreen({super.key});

  @override
  State<FormsScreen> createState() => _FormsScreenState();
}

class _FormsScreenState extends State<FormsScreen> {
  List<XForm> _forms = [];
  final Map<String, int> _counts = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _load() async {
    try {
      final f = await FormRepo.forms();
      final c = <String, int>{};
      for (final x in f) {
        c[x.id] = await FormRepo.countRecords(x.id);
      }
      if (mounted) {
        setState(() {
          _forms = f;
          _counts
            ..clear()
            ..addAll(c);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      _snack('تعذر قراءة النماذج: $e');
    }
  }

  Future<void> _import() async {
    try {
      final r = await FilePicker.pickFiles(
          type: FileType.custom, allowedExtensions: ['xlsx']);
      if (r == null || r.files.isEmpty || r.files.first.path == null) return;
      final pf = r.files.first;
      final bytes = await File(pf.path!).readAsBytes();
      final base =
      pf.name.replaceAll(RegExp(r'\.xlsx$', caseSensitive: false), '');
      final res = XlsForm.import(bytes, fallbackTitle: base);
      if (!mounted) return;
      final langs = res.form.languages;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(res.form.title, style: GoogleFonts.cairo()),
            content: SingleChildScrollView(
              child: Text(
                  'عدد الأسئلة: ${res.form.questionCount}\n'
                      'اللغات: ${langs.isEmpty ? 'لغة واحدة' : langs.join('، ')}'
                      '${res.warnings.isEmpty ? '' : '\n\nتنبيهات:\n- ${res.warnings.join('\n- ')}'}',
                  style: GoogleFonts.cairo(height: 1.6)),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text('إلغاء', style: GoogleFonts.cairo())),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text('استيراد',
                      style: GoogleFonts.cairo(fontWeight: FontWeight.w700))),
            ],
          ),
        ),
      );
      if (ok != true) return;
      await FormRepo.saveForm(res.form);
      await _load();
      _snack('تم استيراد النموذج');
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _addSample() async {
    await FormRepo.saveForm(XlsForm.sample());
    await _load();
  }

  Future<void> _exportForm(XForm f) async {
    try {
      final bytes = XlsForm.exportForm(f);
      if (bytes == null) throw Exception('تعذر إنشاء الملف');
      if (!mounted) return;
      await showExportSheet(
        context,
        baseName: 'xlsform_${_safe(f.title)}',
        ext: 'xlsx',
        bytes: bytes,
        mime:
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        mimeType: MimeType.microsoftExcel,
      );
    } catch (e) {
      _snack('تعذر التصدير: $e');
    }
  }

  Future<void> _delete(XForm f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('حذف "${f.title}" مع كل إجاباته؟', style: GoogleFonts.cairo()),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('إلغاء', style: GoogleFonts.cairo())),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('حذف',
                    style: GoogleFonts.cairo(color: Colors.red))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await FormRepo.deleteForm(f.id);
    await _load();
  }

  Future<void> _fill(XForm f) async {
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => FormFillScreen(form: f)));
    _load();
  }

  Future<void> _records(XForm f) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => RecordsScreen(form: f)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.navy,
          foregroundColor: Colors.white,
          title: Text('النماذج',
              style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
          actions: [
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'sample') _addSample();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'sample',
                    child: Text('إضافة نموذج تجريبي', style: GoogleFonts.cairo())),
              ],
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppColors.gold,
          foregroundColor: AppColors.navyDark,
          onPressed: _import,
          icon: const Icon(Icons.upload_file_rounded),
          label: Text('استيراد XLSForm',
              style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _forms.isEmpty
            ? Center(
          child: Padding(
            padding: const EdgeInsets.all(30),
            child: Text(
                'لا توجد نماذج بعد.\nاستورد ملف XLSForm (من KoboToolbox أو ODK)، أو أضف نموذجاً تجريبياً من القائمة ⋮',
                textAlign: TextAlign.center,
                style: GoogleFonts.cairo(
                    color: AppColors.textMuted, height: 1.7)),
          ),
        )
            : ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          children: [
            for (final f in _forms)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                        color: AppColors.navy.withOpacity(0.06),
                        blurRadius: 14,
                        offset: const Offset(0, 6)),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.dynamic_form_rounded,
                          color: AppColors.navy),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(f.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.cairo(
                                fontSize: 16,
                                fontWeight: FontWeight.w700)),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (v) {
                          if (v == 'export') _exportForm(f);
                          if (v == 'delete') _delete(f);
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'export',
                              child: Text('تصدير كـ XLSForm',
                                  style: GoogleFonts.cairo())),
                          PopupMenuItem(
                              value: 'delete',
                              child: Text('حذف',
                                  style: GoogleFonts.cairo(
                                      color: Colors.red))),
                        ],
                      ),
                    ]),
                    Text(
                        '${f.questionCount} سؤال  •  ${_counts[f.id] ?? 0} إجابة'
                            '${f.languages.length > 1 ? '  •  ${f.languages.length} لغات' : ''}',
                        style: GoogleFonts.cairo(
                            fontSize: 12, color: AppColors.textMuted)),
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 44,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.gold,
                              foregroundColor: AppColors.navyDark,
                              shape: RoundedRectangleBorder(
                                  borderRadius:
                                  BorderRadius.circular(14)),
                            ),
                            onPressed: () => _fill(f),
                            icon: const Icon(Icons.edit_note_rounded),
                            label: Text('تعبئة جديدة',
                                style: GoogleFonts.cairo(
                                    fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton(
                            onPressed: () => _records(f),
                            child: Text('الإجابات',
                                style: GoogleFonts.cairo()),
                          ),
                        ),
                      ),
                    ]),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ============================ إجابات النموذج ============================
class RecordsScreen extends StatefulWidget {
  final XForm form;
  const RecordsScreen({super.key, required this.form});

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  List<XRecord> _recs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _load() async {
    final r = await FormRepo.records(widget.form.id);
    if (mounted) {
      setState(() {
        _recs = r;
        _loading = false;
      });
    }
  }

  String _title(XRecord r) {
    for (final q in widget.form.questions) {
      if (!q.isData || q.type == 'image' || q.type == 'geopoint') continue;
      final v = r.answers[q.name];
      if (v != null && v.toString().trim().isNotEmpty) {
        return v is List ? v.join('، ') : v.toString();
      }
    }
    return r.id;
  }

  Future<void> _fill([XRecord? r]) async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => FormFillScreen(form: widget.form, record: r)));
    if (ok == true) _load();
  }

  Future<void> _export(bool xlsx) async {
    if (_recs.isEmpty) {
      _snack('لا توجد إجابات للتصدير');
      return;
    }
    try {
      final Uint8List? bytes = xlsx
          ? XlsForm.recordsXlsx(widget.form, _recs)
          : XlsForm.recordsCsv(widget.form, _recs);
      if (bytes == null) throw Exception('تعذر إنشاء الملف');
      if (!mounted) return;
      await showExportSheet(
        context,
        baseName:
        '${_safe(widget.form.title)}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}',
        ext: xlsx ? 'xlsx' : 'csv',
        bytes: bytes,
        mime: xlsx
            ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
            : 'text/csv',
        mimeType: xlsx ? MimeType.microsoftExcel : MimeType.csv,
      );
    } catch (e) {
      _snack('تعذر التصدير: $e');
    }
  }

  Future<void> _delete(XRecord r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('حذف هذه الإجابة؟', style: GoogleFonts.cairo()),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('إلغاء', style: GoogleFonts.cairo())),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('حذف',
                    style: GoogleFonts.cairo(color: Colors.red))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await FormRepo.deleteRecord(r.id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.navy,
          foregroundColor: Colors.white,
          title: Text(widget.form.title,
              style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
          actions: [
            PopupMenuButton<String>(
              onSelected: (v) => _export(v == 'xlsx'),
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'xlsx',
                    child: Text('تصدير الإجابات Excel', style: GoogleFonts.cairo())),
                PopupMenuItem(
                    value: 'csv',
                    child: Text('تصدير الإجابات CSV', style: GoogleFonts.cairo())),
              ],
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppColors.gold,
          foregroundColor: AppColors.navyDark,
          onPressed: _fill,
          icon: const Icon(Icons.add_rounded),
          label: Text('تعبئة جديدة',
              style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _recs.isEmpty
            ? Center(
            child: Text('لا توجد إجابات بعد',
                style: GoogleFonts.cairo(color: AppColors.textMuted)))
            : ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          children: [
            for (final r in _recs)
              Card(
                margin: const EdgeInsets.only(bottom: 10),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                child: ListTile(
                  onTap: () => _fill(r),
                  title: Text(_title(r),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.cairo(
                          fontWeight: FontWeight.w700)),
                  subtitle: Text(
                      DateFormat('yyyy/MM/dd HH:mm').format(r.createdAt),
                      style: GoogleFonts.cairo(fontSize: 11)),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded,
                        color: Colors.red),
                    onPressed: () => _delete(r),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ============================ تعبئة النموذج ============================
class FormFillScreen extends StatefulWidget {
  final XForm form;
  final XRecord? record;
  const FormFillScreen({super.key, required this.form, this.record});

  @override
  State<FormFillScreen> createState() => _FormFillScreenState();
}

class _FormFillScreenState extends State<FormFillScreen> {
  late Map<String, dynamic> _a;
  late String _lang;
  final Map<String, String> _errors = {};
  final Map<String, TextEditingController> _ctl = {};
  bool _dirty = false;
  bool _saving = false;

  XForm get f => widget.form;

  @override
  void initState() {
    super.initState();
    _a = Map<String, dynamic>.from(widget.record?.answers ?? {});
    if (widget.record == null) {
      for (final q in f.questions) {
        if (q.isData && q.defaultValue.isNotEmpty) {
          _a[q.name] = q.type == 'select_multiple'
              ? q.defaultValue.split(' ')
              : q.defaultValue;
        }
      }
    }
    final langs = f.languages;
    _lang = langs.contains(f.defaultLang)
        ? f.defaultLang
        : (langs.isEmpty ? '' : langs.first);
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  String _label(XQuestion q) => pickLabel(q.labels, _lang);
  String _hint(XQuestion q) => pickLabel(q.hints, _lang);

  String _latin(String s) {
    const a = '٠١٢٣٤٥٦٧٨٩';
    var o = s;
    for (var i = 0; i < 10; i++) {
      o = o.replaceAll(a[i], '$i');
    }
    return o.replaceAll('٫', '.');
  }

  void _set(String name, dynamic v) {
    setState(() {
      _a[name] = v;
      _dirty = true;
      _errors.remove(name);
    });
  }

  List<String> _multi(String n) =>
      ((_a[n] as List?) ?? const []).map((e) => e.toString()).toList();

  /// الأسئلة الظاهرة حسب relevant (وللمجموعات تنطبق على ما بداخلها)
  List<XQuestion> _visible() {
    final stack = <bool>[];
    final out = <XQuestion>[];
    for (final q in f.questions) {
      if (q.type == 'end') {
        if (stack.isNotEmpty) stack.removeLast();
        continue;
      }
      final parentOk = stack.every((e) => e);
      final rel = XExpr.test(q.relevant, _a);
      if (q.type == 'group') {
        stack.add(parentOk && rel);
        if (parentOk && rel) out.add(q);
        continue;
      }
      if (parentOk && rel) out.add(q);
    }
    return out;
  }

  bool _validate(List<XQuestion> vis) {
    _errors.clear();
    for (final q in vis) {
      if (!q.isData) continue;
      final v = _a[q.name];
      final empty = v == null ||
          (v is String && v.trim().isEmpty) ||
          (v is List && v.isEmpty);
      if (empty) {
        if (q.required) _errors[q.name] = 'هذا الحقل مطلوب';
        continue;
      }
      final s = v.toString().trim();
      if (q.type == 'integer' && int.tryParse(_latin(s)) == null) {
        _errors[q.name] = 'أدخل رقماً صحيحاً';
        continue;
      }
      if (q.type == 'decimal' && double.tryParse(_latin(s)) == null) {
        _errors[q.name] = 'أدخل رقماً';
        continue;
      }
      if (q.constraint.isNotEmpty) {
        final dot = (q.type == 'integer' || q.type == 'decimal')
            ? (num.tryParse(_latin(s)) ?? v)
            : v;
        if (!XExpr.test(q.constraint, _a, dot: dot)) {
          final m = pickLabel(q.constraintMsg, _lang);
          _errors[q.name] = m.isEmpty ? 'القيمة غير مقبولة' : m;
        }
      }
    }
    return _errors.isEmpty;
  }

  Future<void> _save() async {
    final vis = _visible();
    if (!_validate(vis)) {
      setState(() {});
      _snack('أكمل الحقول المطلوبة (${_errors.length})');
      return;
    }
    setState(() => _saving = true);
    try {
      final keep = <String, dynamic>{};
      for (final q in vis) {
        if (!q.isData) continue;
        final v = _a[q.name];
        if (v == null) continue;
        if (v is String && v.trim().isEmpty) continue;
        if (v is List && v.isEmpty) continue;
        keep[q.name] = (q.type == 'integer' || q.type == 'decimal')
            ? _latin(v.toString().trim())
            : v;
      }
      final now = DateTime.now();
      await FormRepo.saveRecord(XRecord(
        id: widget.record?.id ?? newId('r'),
        formId: f.id,
        answers: keep,
        createdAt: widget.record?.createdAt ?? now,
        updatedAt: now,
      ));
      _dirty = false;
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      _snack('تعذر الحفظ: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _askLeave() async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('خروج بدون حفظ؟', style: GoogleFonts.cairo()),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('بقاء', style: GoogleFonts.cairo())),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('خروج',
                    style: GoogleFonts.cairo(color: Colors.red))),
          ],
        ),
      ),
    );
    if (r == true && mounted) {
      _dirty = false;
      Navigator.of(context).pop();
    }
  }

  // ----------- أدوات الإدخال -----------
  String _two(int n) => n.toString().padLeft(2, '0');

  Future<void> _pickDate(XQuestion q) async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: now,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100));
    if (d == null) return;
    final day = DateFormat('yyyy-MM-dd').format(d);
    if (q.type == 'date') {
      _set(q.name, day);
      return;
    }
    if (!mounted) return;
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(now));
    if (t == null) return;
    _set(q.name, '${day}T${_two(t.hour)}:${_two(t.minute)}');
  }

  Future<void> _pickTime(XQuestion q) async {
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(DateTime.now()));
    if (t != null) _set(q.name, '${_two(t.hour)}:${_two(t.minute)}');
  }

  Future<void> _gps(XQuestion q) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _snack('فعّل خدمة الموقع (GPS)');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _snack('صلاحية الموقع مرفوضة');
        return;
      }
      Position? p;
      try {
        p = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.best,
                timeLimit: Duration(seconds: 25)));
      } catch (_) {
        p = await Geolocator.getLastKnownPosition();
      }
      if (p == null) {
        _snack('تعذر التقاط الموقع. جرّب في مكان مفتوح');
        return;
      }
      _set(q.name, '${p.latitude} ${p.longitude} ${p.altitude} ${p.accuracy}');
    } catch (e) {
      _snack('تعذر التقاط الموقع: $e');
    }
  }

  Future<void> _photo(XQuestion q, ImageSource src) async {
    try {
      final x = await ImagePicker()
          .pickImage(source: src, imageQuality: 70, maxWidth: 1600);
      if (x == null) return;
      final base = await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/form_photos');
      if (!await dir.exists()) await dir.create(recursive: true);
      final dest = '${dir.path}/${newId('i')}.jpg';
      await File(x.path).copy(dest);
      _set(q.name, dest);
    } catch (e) {
      _snack('تعذر إضافة الصورة: $e');
    }
  }

  InputDecoration _dec() => InputDecoration(
    isDense: true,
    filled: true,
    fillColor: const Color(0xFFF4F6F9),
    border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none),
  );

  Widget _input(XQuestion q) {
    switch (q.type) {
      case 'text':
      case 'integer':
      case 'decimal':
        final c = _ctl.putIfAbsent(
            q.name, () => TextEditingController(text: _a[q.name]?.toString() ?? ''));
        return TextField(
          controller: c,
          keyboardType: q.type == 'text'
              ? TextInputType.text
              : TextInputType.numberWithOptions(decimal: q.type == 'decimal'),
          onChanged: (v) => _set(q.name, v),
          decoration: _dec(),
        );
      case 'select_one':
        final cs = f.choices[q.listName] ?? const <XChoice>[];
        return Wrap(spacing: 8, runSpacing: 4, children: [
          for (final c in cs)
            ChoiceChip(
              label: Text(pickLabel(c.labels, _lang), style: GoogleFonts.cairo()),
              selected: _a[q.name] == c.name,
              onSelected: (v) => _set(q.name, v ? c.name : ''),
            ),
        ]);
      case 'select_multiple':
        final cs = f.choices[q.listName] ?? const <XChoice>[];
        final cur = _multi(q.name);
        return Wrap(spacing: 8, runSpacing: 4, children: [
          for (final c in cs)
            FilterChip(
              label: Text(pickLabel(c.labels, _lang), style: GoogleFonts.cairo()),
              selected: cur.contains(c.name),
              onSelected: (v) {
                final n = List<String>.from(cur);
                v ? n.add(c.name) : n.remove(c.name);
                _set(q.name, n);
              },
            ),
        ]);
      case 'date':
      case 'datetime':
        return OutlinedButton.icon(
          onPressed: () => _pickDate(q),
          icon: const Icon(Icons.calendar_today_rounded, size: 18),
          label: Text(
              (_a[q.name]?.toString() ?? '').isEmpty
                  ? 'اختر التاريخ'
                  : _a[q.name].toString().replaceFirst('T', '  '),
              style: GoogleFonts.cairo()),
        );
      case 'time':
        return OutlinedButton.icon(
          onPressed: () => _pickTime(q),
          icon: const Icon(Icons.schedule_rounded, size: 18),
          label: Text(
              (_a[q.name]?.toString() ?? '').isEmpty
                  ? 'اختر الوقت'
                  : _a[q.name].toString(),
              style: GoogleFonts.cairo()),
        );
      case 'geopoint':
        final v = (_a[q.name]?.toString() ?? '').split(' ');
        return Row(children: [
          Expanded(
            child: Text(
                v.length >= 2
                    ? '${double.tryParse(v[0])?.toStringAsFixed(6) ?? v[0]}, ${double.tryParse(v[1])?.toStringAsFixed(6) ?? v[1]}'
                    : 'لم يُلتقط الموقع بعد',
                style: GoogleFonts.cairo(fontSize: 13)),
          ),
          TextButton.icon(
            onPressed: () => _gps(q),
            icon: const Icon(Icons.my_location_rounded, size: 18),
            label: Text(v.length >= 2 ? 'تحديث' : 'التقاط',
                style: GoogleFonts.cairo()),
          ),
        ]);
      case 'image':
        final path = _a[q.name]?.toString() ?? '';
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (path.isNotEmpty && File(path).existsSync())
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(File(path), height: 110, fit: BoxFit.cover)),
            ),
          Row(children: [
            TextButton.icon(
              onPressed: () => _photo(q, ImageSource.camera),
              icon: const Icon(Icons.photo_camera_rounded, size: 18),
              label: Text('كاميرا', style: GoogleFonts.cairo()),
            ),
            TextButton.icon(
              onPressed: () => _photo(q, ImageSource.gallery),
              icon: const Icon(Icons.photo_library_rounded, size: 18),
              label: Text('المعرض', style: GoogleFonts.cairo()),
            ),
          ]),
        ]);
    }
    return const SizedBox.shrink();
  }

  Widget _item(XQuestion q) {
    if (q.type == 'group') {
      return Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(_label(q),
            style: GoogleFonts.cairo(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.navy)),
      );
    }
    final err = _errors[q.name];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: err == null ? null : Border.all(color: Colors.red),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(q.required ? '${_label(q)} *' : _label(q),
              style: GoogleFonts.cairo(
                  fontWeight: FontWeight.w700,
                  fontSize: q.type == 'note' ? 13 : 14)),
          if (_hint(q).isNotEmpty)
            Text(_hint(q),
                style: GoogleFonts.cairo(fontSize: 11, color: AppColors.textMuted)),
          if (q.type != 'note') ...[
            const SizedBox(height: 8),
            _input(q),
          ],
          if (err != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(err,
                  style: GoogleFonts.cairo(fontSize: 11, color: Colors.red)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vis = _visible();
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askLeave();
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: AppColors.background,
          appBar: AppBar(
            backgroundColor: AppColors.navy,
            foregroundColor: Colors.white,
            title: Text(f.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
            actions: [
              if (f.languages.length > 1)
                PopupMenuButton<String>(
                  tooltip: 'اللغة',
                  icon: const Icon(Icons.translate_rounded),
                  onSelected: (v) => setState(() => _lang = v),
                  itemBuilder: (_) => [
                    for (final l in f.languages)
                      PopupMenuItem(value: l, child: Text(l)),
                  ],
                ),
            ],
          ),
          body: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
            children: [
              for (final q in vis) _item(q),
              const SizedBox(height: 8),
              SizedBox(
                height: 54,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.gold,
                    foregroundColor: AppColors.navyDark,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_rounded),
                  label: Text('حفظ الإجابة',
                      style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}