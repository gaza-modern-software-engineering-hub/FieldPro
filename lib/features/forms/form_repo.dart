import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../../core/database.dart';
import 'xlsform.dart';

/// تخزين النماذج والإجابات (جداول تُنشأ عند أول استخدام، بدون تغيير نسخة القاعدة)
class FormRepo {
  static bool _ready = false;

  static Future<Database> _db() async {
    final d = await AppDatabase.instance.db;
    if (!_ready) {
      await d.execute(
          'CREATE TABLE IF NOT EXISTS forms (id TEXT PRIMARY KEY, title TEXT NOT NULL, json TEXT NOT NULL, created_at TEXT NOT NULL)');
      await d.execute(
          'CREATE TABLE IF NOT EXISTS form_records (id TEXT PRIMARY KEY, form_id TEXT NOT NULL, data TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)');
      _ready = true;
    }
    return d;
  }

  static Future<List<XForm>> forms() async {
    final d = await _db();
    final rows = await d.query('forms', orderBy: 'created_at DESC');
    final out = <XForm>[];
    for (final r in rows) {
      try {
        out.add(XForm.decode(r['json'] as String));
      } catch (_) {}
    }
    return out;
  }

  static Future<void> saveForm(XForm f) async {
    final d = await _db();
    await d.insert(
        'forms',
        {
          'id': f.id,
          'title': f.title,
          'json': f.encode(),
          'created_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> deleteForm(String id) async {
    final d = await _db();
    await d.delete('form_records', where: 'form_id = ?', whereArgs: [id]);
    await d.delete('forms', where: 'id = ?', whereArgs: [id]);
  }

  static Future<int> countRecords(String formId) async {
    final d = await _db();
    return Sqflite.firstIntValue(await d.rawQuery(
        'SELECT COUNT(*) FROM form_records WHERE form_id = ?', [formId])) ??
        0;
  }

  static Future<List<XRecord>> records(String formId) async {
    final d = await _db();
    final rows = await d.query('form_records',
        where: 'form_id = ?', whereArgs: [formId], orderBy: 'created_at DESC');
    return rows
        .map((r) => XRecord(
      id: r['id'] as String,
      formId: r['form_id'] as String,
      answers: Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
      createdAt: DateTime.tryParse(r['created_at'] as String) ?? DateTime.now(),
      updatedAt: DateTime.tryParse(r['updated_at'] as String) ?? DateTime.now(),
    ))
        .toList();
  }

  static Future<void> saveRecord(XRecord r) async {
    final d = await _db();
    await d.insert(
        'form_records',
        {
          'id': r.id,
          'form_id': r.formId,
          'data': jsonEncode(r.answers),
          'created_at': r.createdAt.toIso8601String(),
          'updated_at': r.updatedAt.toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> deleteRecord(String id) async {
    final d = await _db();
    await d.delete('form_records', where: 'id = ?', whereArgs: [id]);
  }
}