import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../core/app_config.dart';
import '../../core/database.dart';

class TeamForm {
  final String id, name, url, addedBy;
  TeamForm({
    required this.id,
    required this.name,
    required this.url,
    this.addedBy = '',
  });
}

/// نماذج الفريق: المسؤول ينشر الرابط مرة، والكل يشوفه (وتُخزَّن نسخة للعمل بدون إنترنت)
class TeamForms {
  static const _cacheKey = 'team_forms_cache';
  static const _adminKey = 'team_admin_code';

  static String get _base =>
      AppConfig.proxyUrl.trim().replaceAll(RegExp(r'/+$'), '');
  static Map<String, String> get _h => {'x-app-token': AppConfig.appToken};

  static Future<String> adminCode() async =>
      (await AppDatabase.instance.getSetting(_adminKey)) ?? '';
  static Future<bool> isAdmin() async => (await adminCode()).isNotEmpty;
  static Future<void> setAdminCode(String c) =>
      AppDatabase.instance.setSetting(_adminKey, c);

  static List<TeamForm> _parse(List list) {
    final out = <TeamForm>[];
    for (final e in list) {
      if (e is! Map) continue;
      final id = (e['id'] ?? '').toString();
      final url = (e['url'] ?? '').toString();
      if (id.isEmpty || url.isEmpty) continue;
      out.add(TeamForm(
        id: id,
        name: (e['name'] ?? '').toString(),
        url: url,
        addedBy: (e['added_by'] ?? '').toString(),
      ));
    }
    return out;
  }

  static Future<List<TeamForm>> cached() async {
    final v = await AppDatabase.instance.getSetting(_cacheKey);
    if (v == null || v.isEmpty) return [];
    try {
      return _parse(jsonDecode(v) as List);
    } catch (_) {
      return [];
    }
  }

  /// يحدّث من الخادم؛ عند الفشل يرجع النسخة المخزّنة
  static Future<List<TeamForm>> refresh() async {
    if (_base.isEmpty) return cached();
    try {
      final r = await http
          .get(Uri.parse('$_base/api/forms'), headers: _h)
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        final list = (j['forms'] as List?) ?? [];
        await AppDatabase.instance.setSetting(_cacheKey, jsonEncode(list));
        return _parse(list);
      }
    } catch (_) {}
    return cached();
  }

  static String _err(http.Response r) {
    switch (r.statusCode) {
      case 401:
        return 'الكلمة السرية بالتطبيق غير مطابقة للخادم';
      case 403:
        return 'كود المسؤول غير صحيح';
      case 503:
        return 'كود المسؤول غير مفعّل على الخادم';
      case 400:
        return 'بيانات غير صالحة (الرابط لازم يبدأ بـ https://)';
      default:
        return 'خطأ من الخادم (${r.statusCode})';
    }
  }

  static String _net(Object e) =>
      'لا يوجد اتصال بالإنترنت، حاول لاحقاً';

  /// null = نجح، وإلا رسالة الخطأ
  static Future<String?> checkAdmin(String code) async {
    try {
      final r = await http
          .get(Uri.parse('$_base/api/admin/check'),
          headers: {..._h, 'x-admin-token': code})
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200 ? null : _err(r);
    } catch (e) {
      return _net(e);
    }
  }

  static Future<String?> publish(TeamForm f, String addedBy) async {
    try {
      final r = await http
          .post(Uri.parse('$_base/api/forms'),
          headers: {
            ..._h,
            'x-admin-token': await adminCode(),
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'id': f.id,
            'name': f.name,
            'url': f.url,
            'added_by': addedBy,
          }))
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200 ? null : _err(r);
    } catch (e) {
      return _net(e);
    }
  }

  static Future<String?> remove(String id) async {
    try {
      final r = await http
          .delete(Uri.parse('$_base/api/forms/$id'),
          headers: {..._h, 'x-admin-token': await adminCode()})
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200 ? null : _err(r);
    } catch (e) {
      return _net(e);
    }
  }
}