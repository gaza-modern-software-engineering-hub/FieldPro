import 'dart:convert';
import 'dart:typed_data';
import 'package:excel/excel.dart';
import 'package:sqflite/sqflite.dart';
import 'package:xml/xml.dart';
import '../../core/database.dart';

/// سكربت يلتقط نسخة من إجابات Enketo (Kobo/ODK) لحظة الإرسال دون منعها
const kHookJs = r"""(function () {
  if (window.__fpHooked) return;
  window.__fpHooked = true;
  function send(x) { try { FieldProCapture.postMessage(x); } catch (e) {} }
  function grab(fd) {
    try {
      if (!fd || typeof FormData === 'undefined' || !(fd instanceof FormData)) return;
      var f = fd.get('xml_submission_file');
      if (f && typeof f.text === 'function') f.text().then(send);
      else if (typeof f === 'string') send(f);
    } catch (e) {}
  }
  var of = window.fetch;
  if (of) {
    window.fetch = function (input, init) {
      try {
        if (init && init.body) grab(init.body);
        else if (typeof Request !== 'undefined' && input instanceof Request && input.method !== 'GET') {
          input.clone().formData().then(grab).catch(function () {});
        }
      } catch (e) {}
      return of.apply(this, arguments);
    };
  }
  var os = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function (body) {
    try { if (body) grab(body); } catch (e) {}
    return os.apply(this, arguments);
  };
})();
""";

class WebLink {
  final String id, name, url;
  WebLink(this.id, this.name, this.url);
}

class WebCapture {
  final String id, linkId;
  final Map<String, String> data;
  final DateTime createdAt;
  WebCapture(this.id, this.linkId, this.data, this.createdAt);
}

class WebRepo {
  static bool _ready = false;

  static Future<Database> _db() async {
    final d = await AppDatabase.instance.db;
    if (!_ready) {
      await d.execute(
          'CREATE TABLE IF NOT EXISTS web_links (id TEXT PRIMARY KEY, name TEXT NOT NULL, url TEXT NOT NULL, created_at TEXT NOT NULL)');
      await d.execute(
          'CREATE TABLE IF NOT EXISTS web_captures (id TEXT PRIMARY KEY, link_id TEXT NOT NULL, data TEXT NOT NULL, created_at TEXT NOT NULL)');
      _ready = true;
    }
    return d;
  }

  static Future<List<WebLink>> links() async {
    final d = await _db();
    final r = await d.query('web_links', orderBy: 'created_at DESC');
    return r
        .map((e) => WebLink(e['id'] as String, e['name'] as String, e['url'] as String))
        .toList();
  }

  static Future<void> saveLink(WebLink l) async {
    final d = await _db();
    await d.insert(
        'web_links',
        {
          'id': l.id,
          'name': l.name,
          'url': l.url,
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> deleteLink(String id) async {
    final d = await _db();
    await d.delete('web_captures', where: 'link_id = ?', whereArgs: [id]);
    await d.delete('web_links', where: 'id = ?', whereArgs: [id]);
  }

  static Future<int> countCaptures(String linkId) async {
    final d = await _db();
    return Sqflite.firstIntValue(await d.rawQuery(
        'SELECT COUNT(*) FROM web_captures WHERE link_id = ?', [linkId])) ??
        0;
  }

  static Future<List<WebCapture>> captures(String linkId) async {
    final d = await _db();
    final r = await d.query('web_captures',
        where: 'link_id = ?', whereArgs: [linkId], orderBy: 'created_at ASC');
    return r
        .map((e) => WebCapture(
      e['id'] as String,
      e['link_id'] as String,
      Map<String, String>.from(jsonDecode(e['data'] as String) as Map),
      DateTime.tryParse(e['created_at'] as String) ?? DateTime.now(),
    ))
        .toList();
  }

  /// يحوّل XML الإجابة إلى صف: مفتاح لكل عنصر (المسار بين المجموعات بـ /)
  static ({Map<String, String> row, String instanceId}) flatten(String xml) {
    final doc = XmlDocument.parse(xml);
    final out = <String, String>{};
    var iid = '';
    void walk(XmlElement e, String prefix) {
      for (final c in e.children.whereType<XmlElement>()) {
        final n = c.name.local;
        if (n == 'meta' && prefix.isEmpty) {
          for (final m in c.children.whereType<XmlElement>()) {
            if (m.name.local == 'instanceID') iid = m.innerText.trim();
          }
          continue;
        }
        final p = prefix.isEmpty ? n : '$prefix/$n';
        if (c.children.whereType<XmlElement>().isEmpty) {
          final v = c.innerText.trim();
          out[p] = out.containsKey(p) ? '${out[p]} | $v' : v;
        } else {
          walk(c, p);
        }
      }
    }

    walk(doc.rootElement, '');
    return (row: out, instanceId: iid);
  }

  /// يحفظ نسخة الإجابة. يرجع true إن كانت جديدة (وليست تكراراً لنفس الإرسال)
  static Future<bool> saveCaptureXml(String linkId, String xml) async {
    final f = flatten(xml);
    if (f.row.isEmpty) return false;
    final d = await _db();
    final id = f.instanceId.isNotEmpty
        ? '${linkId}_${f.instanceId}'
        : 'c_${DateTime.now().microsecondsSinceEpoch}';
    final ex = await d.query('web_captures',
        columns: ['id'], where: 'id = ?', whereArgs: [id]);
    await d.insert(
        'web_captures',
        {
          'id': id,
          'link_id': linkId,
          'data': jsonEncode(f.row),
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    return ex.isEmpty;
  }

  // ---------------- تصدير ----------------
  static List<String> columns(List<WebCapture> caps) {
    final seen = <String>{};
    final cols = <String>[];
    for (final c in caps) {
      for (final k in c.data.keys) {
        if (seen.add(k)) cols.add(k);
      }
    }
    return cols;
  }

  static String _stamp(DateTime d) =>
      d.toIso8601String().split('.').first.replaceFirst('T', ' ');

  static Uint8List? xlsx(List<WebCapture> caps) {
    final cols = columns(caps);
    final x = Excel.createExcel();
    final s = x['data'];
    s.isRTL = true;
    s.appendRow(<CellValue?>[
      for (final c in [...cols, '_submitted_at']) TextCellValue(c)
    ]);
    for (final c in caps) {
      s.appendRow(<CellValue?>[
        for (final k in cols) TextCellValue(c.data[k] ?? ''),
        TextCellValue(_stamp(c.createdAt)),
      ]);
    }
    x.delete('Sheet1');
    final data = x.save();
    return data == null ? null : Uint8List.fromList(data);
  }

  static String _csv(String s) =>
      (s.contains(',') || s.contains('"') || s.contains('\n'))
          ? '"${s.replaceAll('"', '""')}"'
          : s;

  static Uint8List csv(List<WebCapture> caps) {
    final cols = columns(caps);
    final b = StringBuffer('\uFEFF')
      ..writeln([...cols, '_submitted_at'].map(_csv).join(','));
    for (final c in caps) {
      b.writeln([...cols.map((k) => c.data[k] ?? ''), _stamp(c.createdAt)]
          .map(_csv)
          .join(','));
    }
    return Uint8List.fromList(utf8.encode(b.toString()));
  }
}