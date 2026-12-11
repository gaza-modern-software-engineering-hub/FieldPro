import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:xml/xml.dart';

const kDataless = {'group', 'end', 'note'};
const _metaTypes = {
  'start', 'end', 'today', 'deviceid', 'subscriberid', 'simserial',
  'phonenumber', 'username', 'email', 'audit', 'calculate', 'start-geopoint'
};

String pickLabel(Map<String, String> m, String lang) =>
    m[lang] ?? m[''] ?? (m.isEmpty ? '' : m.values.first);

class XChoice {
  final String name;
  final Map<String, String> labels;
  XChoice(this.name, this.labels);
  Map<String, dynamic> toJson() => {'n': name, 'l': labels};
  factory XChoice.fromJson(Map<String, dynamic> j) =>
      XChoice(j['n'] as String, Map<String, String>.from(j['l'] as Map));
}

class XQuestion {
  final String type, name, relevant, constraint, listName, defaultValue;
  final Map<String, String> labels, hints, constraintMsg;
  final bool required;
  XQuestion({
    required this.type,
    this.name = '',
    this.labels = const {},
    this.hints = const {},
    this.required = false,
    this.relevant = '',
    this.constraint = '',
    this.constraintMsg = const {},
    this.listName = '',
    this.defaultValue = '',
  });
  bool get isData => !kDataless.contains(type);
  Map<String, dynamic> toJson() => {
    't': type, 'n': name, 'l': labels, 'h': hints, 'r': required,
    'rv': relevant, 'c': constraint, 'cm': constraintMsg,
    'ln': listName, 'd': defaultValue,
  };
  factory XQuestion.fromJson(Map<String, dynamic> j) => XQuestion(
    type: j['t'] as String,
    name: (j['n'] ?? '') as String,
    labels: Map<String, String>.from(j['l'] as Map),
    hints: Map<String, String>.from(j['h'] as Map),
    required: j['r'] == true,
    relevant: (j['rv'] ?? '') as String,
    constraint: (j['c'] ?? '') as String,
    constraintMsg: Map<String, String>.from(j['cm'] as Map),
    listName: (j['ln'] ?? '') as String,
    defaultValue: (j['d'] ?? '') as String,
  );
}

class XForm {
  final String id, title, version, defaultLang;
  final List<XQuestion> questions;
  final Map<String, List<XChoice>> choices;
  XForm({
    required this.id,
    required this.title,
    this.version = '',
    this.defaultLang = '',
    required this.questions,
    required this.choices,
  });

  List<String> get languages {
    final s = <String>{};
    void add(Map<String, String> m) {
      for (final k in m.keys) {
        if (k.isNotEmpty) s.add(k);
      }
    }

    for (final q in questions) {
      add(q.labels);
      add(q.hints);
    }
    for (final l in choices.values) {
      for (final c in l) {
        add(c.labels);
      }
    }
    return s.toList();
  }

  int get questionCount => questions.where((q) => q.isData).length;

  Map<String, dynamic> toJson() => {
    'id': id, 'title': title, 'version': version, 'dl': defaultLang,
    'q': questions.map((q) => q.toJson()).toList(),
    'c': {
      for (final e in choices.entries)
        e.key: e.value.map((c) => c.toJson()).toList()
    },
  };

  String encode() => jsonEncode(toJson());

  factory XForm.decode(String s) {
    final j = jsonDecode(s) as Map<String, dynamic>;
    return XForm(
      id: j['id'] as String,
      title: j['title'] as String,
      version: (j['version'] ?? '') as String,
      defaultLang: (j['dl'] ?? '') as String,
      questions: (j['q'] as List)
          .map((e) => XQuestion.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      choices: {
        for (final e in (j['c'] as Map).entries)
          e.key as String: (e.value as List)
              .map((c) => XChoice.fromJson(Map<String, dynamic>.from(c as Map)))
              .toList()
      },
    );
  }
}

class XRecord {
  final String id, formId;
  final Map<String, dynamic> answers;
  final DateTime createdAt, updatedAt;
  XRecord({
    required this.id,
    required this.formId,
    required this.answers,
    required this.createdAt,
    required this.updatedAt,
  });
}

class XlsImport {
  final XForm form;
  final List<String> warnings;
  XlsImport(this.form, this.warnings);
}

// ======================= قارئ xlsx خاص (لا يعتمد على مكتبة excel) =======================
class XlsxReader {
  static List<XmlElement> _desc(XmlNode n, String local) => n.descendants
      .whereType<XmlElement>()
      .where((e) => e.name.local == local)
      .toList();

  static int _colIndex(String ref) {
    var n = 0;
    for (final c in ref.codeUnits) {
      if (c >= 65 && c <= 90) {
        n = n * 26 + (c - 64);
      } else if (c >= 97 && c <= 122) {
        n = n * 26 + (c - 96);
      } else {
        break;
      }
    }
    return n - 1;
  }

  static String _num(String raw) {
    final s = raw.trim();
    final d = double.tryParse(s);
    if (d != null && d == d.roundToDouble() && d.abs() < 1e15) {
      return d.toInt().toString();
    }
    return s;
  }

  /// اسم الورقة -> صفوف (كل صف قائمة نصوص)
  static Map<String, List<List<String>>> read(Uint8List bytes) {
    final arc = ZipDecoder().decodeBytes(bytes);
    ArchiveFile? file(String name) {
      for (final f in arc.files) {
        if (f.isFile && f.name.toLowerCase() == name.toLowerCase()) return f;
      }
      return null;
    }

    String txt(ArchiveFile f) =>
        utf8.decode(f.content as List<int>, allowMalformed: true);

    final wbf = file('xl/workbook.xml');
    if (wbf == null) throw Exception('الملف ليس xlsx صالحاً');

    final shared = <String>[];
    final ssf = file('xl/sharedStrings.xml');
    if (ssf != null) {
      final d = XmlDocument.parse(txt(ssf));
      for (final si in d.rootElement.children
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'si')) {
        final sb = StringBuffer();
        for (final t in _desc(si, 't')) {
          final p = t.parent;
          if (p is XmlElement && p.name.local == 'rPh') continue;
          sb.write(t.innerText);
        }
        shared.add(sb.toString());
      }
    }

    final rels = <String, String>{};
    final rf = file('xl/_rels/workbook.xml.rels');
    if (rf != null) {
      for (final r in _desc(XmlDocument.parse(txt(rf)), 'Relationship')) {
        final id = r.getAttribute('Id');
        final tg = r.getAttribute('Target');
        if (id != null && tg != null) rels[id] = tg;
      }
    }

    final out = <String, List<List<String>>>{};
    final wb = XmlDocument.parse(txt(wbf));
    var idx = 0;
    for (final s in _desc(wb, 'sheet')) {
      idx++;
      final name = s.getAttribute('name') ?? 'sheet$idx';
      String? rid;
      for (final a in s.attributes) {
        if (a.name.local == 'id') rid = a.value;
      }
      var target = rid == null ? null : rels[rid];
      target ??= 'worksheets/sheet$idx.xml';
      target = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      final sf = file(target);
      if (sf == null) continue;
      out[name] = _sheet(XmlDocument.parse(txt(sf)), shared);
    }
    return out;
  }

  static List<List<String>> _sheet(XmlDocument d, List<String> shared) {
    final rows = <List<String>>[];
    for (final r in _desc(d, 'row')) {
      final cells = <int, String>{};
      var maxc = -1;
      var auto = 0;
      for (final c in r.children
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'c')) {
        final ref = c.getAttribute('r');
        final ci = ref == null ? auto : _colIndex(ref);
        auto = ci + 1;
        final t = c.getAttribute('t');
        var v = '';
        if (t == 'inlineStr') {
          v = _desc(c, 't').map((e) => e.innerText).join();
        } else {
          final ve = c.children
              .whereType<XmlElement>()
              .where((e) => e.name.local == 'v')
              .toList();
          final raw = ve.isEmpty ? '' : ve.first.innerText;
          if (t == 's') {
            final i = int.tryParse(raw.trim());
            v = (i != null && i >= 0 && i < shared.length) ? shared[i] : '';
          } else if (t == 'b') {
            v = raw.trim() == '1' ? 'true' : 'false';
          } else if (t == 'str' || t == 'e') {
            v = raw;
          } else {
            v = _num(raw);
          }
        }
        cells[ci] = v.trim();
        if (ci > maxc) maxc = ci;
      }
      final row = List<String>.filled(maxc + 1, '');
      cells.forEach((k, v) {
        if (k >= 0) row[k] = v;
      });
      rows.add(row);
    }
    return rows;
  }
}

// ======================= قراءة وكتابة XLSForm =======================
class XlsForm {
  static List<MapEntry<String, int>> _multi(List<String> row, String base) {
    final out = <MapEntry<String, int>>[];
    for (var i = 0; i < row.length; i++) {
      final raw = row[i].trim();
      final l = raw.toLowerCase();
      if (l == base) {
        out.add(MapEntry('', i));
      } else if (l.startsWith('$base::')) {
        out.add(MapEntry(raw.substring(base.length + 2).trim(), i));
      }
    }
    return out;
  }

  static Map<String, String> _labs(
      List<String> r, List<MapEntry<String, int>> cols) {
    final m = <String, String>{};
    for (final c in cols) {
      if (c.value < r.length) {
        final v = r[c.value].trim();
        if (v.isNotEmpty) m[c.key] = v;
      }
    }
    return m;
  }

  static int? _col(List<String> row, List<String> names) {
    for (var i = 0; i < row.length; i++) {
      if (names.contains(row[i].trim().toLowerCase())) return i;
    }
    return null;
  }

  static String _at(List<String> r, int? i) =>
      (i == null || i >= r.length) ? '' : r[i].trim();

  static XlsImport import(Uint8List bytes, {String fallbackTitle = 'نموذج'}) {
    Map<String, List<List<String>>> sheets;
    try {
      sheets = XlsxReader.read(bytes);
    } catch (e) {
      throw Exception('تعذرت قراءة الملف. هل هو xlsx سليم؟ (يُدعم xlsx فقط)');
    }
    List<List<String>>? find(String n) {
      for (final e in sheets.entries) {
        if (e.key.trim().toLowerCase() == n) return e.value;
      }
      return null;
    }

    final sv = find('survey');
    if (sv == null || sv.isEmpty) {
      throw Exception('لا توجد ورقة survey. هل الملف بصيغة XLSForm؟');
    }
    final warn = <String>[];

    // ---- choices
    final choices = <String, List<XChoice>>{};
    final ch = find('choices');
    if (ch != null && ch.isNotEmpty) {
      final hr = ch.first;
      final cl = _col(hr, ['list_name', 'list name']);
      final cn = _col(hr, ['name']);
      final lc = _multi(hr, 'label');
      for (var i = 1; i < ch.length; i++) {
        final r = ch[i];
        final list = _at(r, cl);
        final name = _at(r, cn);
        if (list.isEmpty || name.isEmpty) continue;
        choices.putIfAbsent(list, () => []).add(XChoice(name, _labs(r, lc)));
      }
    }

    // ---- survey
    final h = sv.first;
    final ct = _col(h, ['type']);
    final cn = _col(h, ['name']);
    final cReq = _col(h, ['required']);
    final cRel = _col(h, ['relevant']);
    final cCon = _col(h, ['constraint']);
    final cDef = _col(h, ['default']);
    final lc = _multi(h, 'label');
    final hc = _multi(h, 'hint');
    final mc = _multi(h, 'constraint_message');
    if (ct == null) throw Exception('ورقة survey بدون عمود type');

    final qs = <XQuestion>[];
    var repeatWarned = false;
    for (var i = 1; i < sv.length; i++) {
      final r = sv[i];
      final type = _at(r, ct);
      if (type.isEmpty) continue;
      final tl =
      type.toLowerCase().replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ');
      final name = _at(r, cn);
      final labels = _labs(r, lc);

      if (tl.startsWith('end ')) {
        qs.add(XQuestion(type: 'end'));
        continue;
      }
      if (_metaTypes.contains(tl)) continue;
      if (tl.startsWith('begin group') || tl.startsWith('begin repeat')) {
        if (tl.startsWith('begin repeat') && !repeatWarned) {
          warn.add('المجموعات المتكررة (repeat) تُعامل كمجموعة عادية');
          repeatWarned = true;
        }
        qs.add(XQuestion(
            type: 'group', name: name, labels: labels, relevant: _at(r, cRel)));
        continue;
      }

      final parts = type.split(RegExp(r'\s+'));
      final base = parts.first.toLowerCase();
      var qt = '';
      var list = '';
      switch (base) {
        case 'text':
        case 'barcode':
          qt = 'text';
          break;
        case 'integer':
        case 'range':
          qt = 'integer';
          break;
        case 'decimal':
          qt = 'decimal';
          break;
        case 'date':
          qt = 'date';
          break;
        case 'time':
          qt = 'time';
          break;
        case 'datetime':
          qt = 'datetime';
          break;
        case 'geopoint':
          qt = 'geopoint';
          break;
        case 'image':
          qt = 'image';
          break;
        case 'note':
          qt = 'note';
          break;
        case 'select_one':
        case 'select_multiple':
          qt = base;
          list = parts.length > 1 ? parts[1] : '';
          if (!choices.containsKey(list)) {
            warn.add('قائمة الخيارات "$list" للسؤال "$name" غير موجودة');
          }
          break;
        default:
          warn.add('نوع غير مدعوم "$type" للسؤال "$name" (تم تخطيه)');
          continue;
      }
      if (name.isEmpty && qt != 'note') continue;
      qs.add(XQuestion(
        type: qt,
        name: name.isEmpty ? 'note_$i' : name,
        labels: labels,
        hints: _labs(r, hc),
        required: ['yes', 'true', 'true()', '1'].contains(_at(r, cReq).toLowerCase()),
        relevant: _at(r, cRel),
        constraint: _at(r, cCon),
        constraintMsg: _labs(r, mc),
        listName: list,
        defaultValue: _at(r, cDef),
      ));
    }

    // ---- settings
    var title = '', ver = '', dl = '';
    final st = find('settings');
    if (st != null && st.length > 1) {
      final hr = st.first;
      final r = st[1];
      title = _at(r, _col(hr, ['form_title']));
      ver = _at(r, _col(hr, ['version']));
      dl = _at(r, _col(hr, ['default_language']));
    }
    if (qs.where((q) => q.isData).isEmpty) {
      throw Exception('لا توجد أسئلة مدعومة بالنموذج');
    }
    final form = XForm(
      id: 'f_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
      title: title.isEmpty ? fallbackTitle : title,
      version: ver,
      defaultLang: dl,
      questions: qs,
      choices: choices,
    );
    return XlsImport(form, warn);
  }

  static List<CellValue?> _cells(List<String> l) =>
      <CellValue?>[for (final v in l) TextCellValue(v)];

  /// تصدير النموذج كملف XLSForm
  static Uint8List? exportForm(XForm f) {
    final langs = f.languages;
    List<String> hdr(String base) =>
        langs.isEmpty ? [base] : [for (final l in langs) '$base::$l'];
    List<String> vals(Map<String, String> m) =>
        langs.isEmpty ? [m[''] ?? ''] : [for (final l in langs) m[l] ?? m[''] ?? ''];

    final x = Excel.createExcel();
    final s = x['survey'];
    s.appendRow(_cells([
      'type', 'name', ...hdr('label'), ...hdr('hint'),
      'required', 'relevant', 'constraint', ...hdr('constraint_message'),
      'default'
    ]));
    for (final q in f.questions) {
      final type = q.type == 'group'
          ? 'begin group'
          : q.type == 'end'
          ? 'end group'
          : q.type == 'select_one' || q.type == 'select_multiple'
          ? '${q.type} ${q.listName}'
          : q.type;
      s.appendRow(_cells([
        type, q.name, ...vals(q.labels), ...vals(q.hints),
        q.required ? 'yes' : '', q.relevant, q.constraint,
        ...vals(q.constraintMsg), q.defaultValue
      ]));
    }
    final c = x['choices'];
    c.appendRow(_cells(['list_name', 'name', ...hdr('label')]));
    for (final e in f.choices.entries) {
      for (final ch in e.value) {
        c.appendRow(_cells([e.key, ch.name, ...vals(ch.labels)]));
      }
    }
    final st = x['settings'];
    st.appendRow(_cells(['form_title', 'form_id', 'version', 'default_language']));
    st.appendRow(_cells([f.title, f.id, f.version, f.defaultLang]));
    x.delete('Sheet1');
    final data = x.save();
    return data == null ? null : Uint8List.fromList(data);
  }

  // ---------------- إجابات ----------------
  static List<String> columns(XForm f) =>
      f.questions.where((q) => q.isData).map((q) => q.name).toList();

  static String _val(dynamic v) {
    if (v == null) return '';
    if (v is List) return v.join(' ');
    return v.toString();
  }

  static String _stamp(DateTime d) =>
      d.toIso8601String().split('.').first.replaceFirst('T', ' ');

  static Uint8List? recordsXlsx(XForm f, List<XRecord> recs) {
    final cols = columns(f);
    final x = Excel.createExcel();
    final s = x['data'];
    s.isRTL = true;
    s.appendRow(_cells([...cols, '_id', '_submission_time']));
    for (final r in recs) {
      s.appendRow(_cells([
        ...cols.map((c) => _val(r.answers[c])),
        r.id,
        _stamp(r.createdAt)
      ]));
    }
    x.delete('Sheet1');
    final data = x.save();
    return data == null ? null : Uint8List.fromList(data);
  }

  static String _csv(String s) =>
      (s.contains(',') || s.contains('"') || s.contains('\n'))
          ? '"${s.replaceAll('"', '""')}"'
          : s;

  static Uint8List recordsCsv(XForm f, List<XRecord> recs) {
    final cols = columns(f);
    final b = StringBuffer('\uFEFF')
      ..writeln([...cols, '_id', '_submission_time'].map(_csv).join(','));
    for (final r in recs) {
      b.writeln([
        ...cols.map((c) => _val(r.answers[c])),
        r.id,
        _stamp(r.createdAt)
      ].map(_csv).join(','));
    }
    return Uint8List.fromList(utf8.encode(b.toString()));
  }

  /// نموذج تجريبي جاهز للتجربة بدون ملف
  static XForm sample() {
    Map<String, String> l(String ar, String en) => {'Arabic': ar, 'English': en};
    return XForm(
      id: 'f_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}',
      title: 'استبيان أسر تجريبي',
      defaultLang: 'Arabic',
      questions: [
        XQuestion(type: 'text', name: 'head_name', required: true, labels: l('اسم رب الأسرة', 'Head of household')),
        XQuestion(
            type: 'integer',
            name: 'members',
            required: true,
            labels: l('عدد الأفراد', 'Household size'),
            constraint: '. >= 1 and . <= 30',
            constraintMsg: l('يجب أن يكون بين 1 و30', 'Must be 1 to 30')),
        XQuestion(type: 'select_one', name: 'has_child', listName: 'yesno', required: true, labels: l('هل يوجد أطفال دون 5 سنوات؟', 'Children under 5?')),
        XQuestion(type: 'integer', name: 'n_child', labels: l('عدد الأطفال', 'Number of children'), relevant: "\${has_child} = 'yes'"),
        XQuestion(type: 'select_multiple', name: 'needs', listName: 'needs', labels: l('أهم الاحتياجات', 'Main needs')),
        XQuestion(type: 'geopoint', name: 'loc', labels: l('موقع الأسرة', 'Household location')),
        XQuestion(type: 'image', name: 'photo', labels: l('صورة', 'Photo')),
      ],
      choices: {
        'yesno': [XChoice('yes', l('نعم', 'Yes')), XChoice('no', l('لا', 'No'))],
        'needs': [
          XChoice('water', l('مياه', 'Water')),
          XChoice('food', l('غذاء', 'Food')),
          XChoice('shelter', l('مأوى', 'Shelter')),
          XChoice('health', l('صحة', 'Health')),
        ],
      },
    );
  }
}

// ======================= تقييم تعابير relevant / constraint =======================
class _Tok {
  final String t, v;
  _Tok(this.t, this.v);
}

class XExpr {
  static bool test(String expr, Map<String, dynamic> a, {dynamic dot}) {
    if (expr.trim().isEmpty) return true;
    try {
      final p = _P(_lex(expr), a, dot);
      return _truthy(p.parse());
    } catch (_) {
      return true; // تعبير غير مدعوم: لا نمنع المستخدم
    }
  }

  static bool _truthy(dynamic v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) return v.isNotEmpty && v != 'false';
    if (v is List) return v.isNotEmpty;
    return v != null;
  }

  static List<_Tok> _lex(String s) {
    final out = <_Tok>[];
    final digit = RegExp(r'[0-9]');
    var i = 0;
    while (i < s.length) {
      final c = s[i];
      if (c.trim().isEmpty) {
        i++;
        continue;
      }
      if (c == r'$' && i + 1 < s.length && s[i + 1] == '{') {
        final e = s.indexOf('}', i);
        if (e < 0) throw 'bad';
        out.add(_Tok('var', s.substring(i + 2, e).trim()));
        i = e + 1;
        continue;
      }
      if (c == "'" || c == '"') {
        final e = s.indexOf(c, i + 1);
        if (e < 0) throw 'bad';
        out.add(_Tok('str', s.substring(i + 1, e)));
        i = e + 1;
        continue;
      }
      if (digit.hasMatch(c) || (c == '.' && i + 1 < s.length && digit.hasMatch(s[i + 1]))) {
        var e = i + 1;
        while (e < s.length && RegExp(r'[0-9.]').hasMatch(s[e])) {
          e++;
        }
        out.add(_Tok('num', s.substring(i, e)));
        i = e;
        continue;
      }
      if (RegExp(r'[A-Za-z_]').hasMatch(c)) {
        var e = i + 1;
        while (e < s.length && RegExp(r'[A-Za-z0-9_\-]').hasMatch(s[e])) {
          e++;
        }
        out.add(_Tok('id', s.substring(i, e)));
        i = e;
        continue;
      }
      if (i + 1 < s.length) {
        final two = s.substring(i, i + 2);
        if (two == '!=' || two == '<=' || two == '>=') {
          out.add(_Tok('op', two));
          i += 2;
          continue;
        }
      }
      if ('=<>+-*'.contains(c)) {
        out.add(_Tok('op', c));
      } else if (c == '(') {
        out.add(_Tok('lp', c));
      } else if (c == ')') {
        out.add(_Tok('rp', c));
      } else if (c == ',') {
        out.add(_Tok('comma', c));
      } else if (c == '.') {
        out.add(_Tok('dot', c));
      } else {
        throw 'bad';
      }
      i++;
    }
    return out;
  }
}

class _P {
  final List<_Tok> t;
  final Map<String, dynamic> a;
  final dynamic dot;
  var p = 0;
  _P(this.t, this.a, this.dot);

  _Tok? get cur => p < t.length ? t[p] : null;
  bool _isId(String v) => cur != null && cur!.t == 'id' && cur!.v == v;
  bool _isOp(String v) => cur != null && cur!.t == 'op' && cur!.v == v;

  dynamic parse() {
    final v = _or();
    if (cur != null) throw 'bad';
    return v;
  }

  dynamic _or() {
    var l = _and();
    while (_isId('or')) {
      p++;
      final r = _and();
      l = XExpr._truthy(l) || XExpr._truthy(r);
    }
    return l;
  }

  dynamic _and() {
    var l = _cmp();
    while (_isId('and')) {
      p++;
      final r = _cmp();
      l = XExpr._truthy(l) && XExpr._truthy(r);
    }
    return l;
  }

  String _s(dynamic v) {
    if (v == null) return '';
    if (v is List) return v.join(' ');
    if (v is double && v == v.roundToDouble()) return v.toInt().toString();
    return v.toString();
  }

  dynamic _cmp() {
    final l = _add();
    final c = cur;
    if (c != null && c.t == 'op' && ['=', '!=', '<', '>', '<=', '>='].contains(c.v)) {
      p++;
      final r = _add();
      final ln = num.tryParse(_s(l));
      final rn = num.tryParse(_s(r));
      int k;
      if (ln != null && rn != null) {
        k = ln.compareTo(rn);
      } else {
        k = _s(l).compareTo(_s(r));
      }
      switch (c.v) {
        case '=':
          return k == 0;
        case '!=':
          return k != 0;
        case '<':
          return k < 0;
        case '>':
          return k > 0;
        case '<=':
          return k <= 0;
        default:
          return k >= 0;
      }
    }
    return l;
  }

  num _n(dynamic v) => v is num ? v : (num.tryParse(_s(v)) ?? 0);

  dynamic _add() {
    var l = _mul();
    while (_isOp('+') || _isOp('-')) {
      final o = cur!.v;
      p++;
      final r = _mul();
      l = o == '+' ? _n(l) + _n(r) : _n(l) - _n(r);
    }
    return l;
  }

  dynamic _mul() {
    var l = _prim();
    while (_isOp('*') || _isId('div') || _isId('mod')) {
      final o = cur!.v;
      p++;
      final r = _prim();
      if (o == '*') {
        l = _n(l) * _n(r);
      } else if (o == 'div') {
        l = _n(l) / _n(r);
      } else {
        l = _n(l) % _n(r);
      }
    }
    return l;
  }

  dynamic _prim() {
    final c = cur;
    if (c == null) throw 'bad';
    if (c.t == 'op' && c.v == '-') {
      p++;
      return -_n(_prim());
    }
    p++;
    switch (c.t) {
      case 'num':
        return num.parse(c.v);
      case 'str':
        return c.v;
      case 'var':
        final v = a[c.v];
        return v ?? '';
      case 'dot':
        return dot ?? '';
      case 'lp':
        final v = _or();
        if (cur == null || cur!.t != 'rp') throw 'bad';
        p++;
        return v;
      case 'id':
        if (cur == null || cur!.t != 'lp') throw 'bad';
        p++;
        final args = <dynamic>[];
        if (cur != null && cur!.t == 'rp') {
          p++;
        } else {
          while (true) {
            args.add(_or());
            if (cur != null && cur!.t == 'comma') {
              p++;
              continue;
            }
            if (cur != null && cur!.t == 'rp') {
              p++;
              break;
            }
            throw 'bad';
          }
        }
        return _call(c.v, args);
    }
    throw 'bad';
  }

  dynamic _call(String f, List<dynamic> x) {
    switch (f) {
      case 'selected':
        final l = x[0] is List ? (x[0] as List).map(_s).toList() : _s(x[0]).split(' ');
        return l.contains(_s(x[1]));
      case 'not':
        return !XExpr._truthy(x[0]);
      case 'count-selected':
        return x[0] is List ? (x[0] as List).length : (_s(x[0]).isEmpty ? 0 : _s(x[0]).split(' ').length);
      case 'string-length':
        return _s(x[0]).length;
      case 'regex':
        return RegExp(_s(x[1])).hasMatch(_s(x[0]));
      case 'if':
        return XExpr._truthy(x[0]) ? x[1] : x[2];
      case 'true':
        return true;
      case 'false':
        return false;
      case 'int':
      case 'number':
        return _n(x[0]);
      case 'today':
        final d = DateTime.now();
        return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      case 'contains':
        return _s(x[0]).contains(_s(x[1]));
    }
    throw 'bad';
  }
}