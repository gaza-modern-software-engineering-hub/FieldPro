import 'dart:typed_data';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/app_colors.dart';
import '../../core/export_service.dart';
import '../visits/visit_models.dart' show newId;
import '../visits/visit_sync.dart' show VisitSync;
import 'team_forms.dart';
import 'web_repo.dart';


// ============================ الشاشة الرئيسية للنماذج ============================
class LinksScreen extends StatefulWidget {
  const LinksScreen({super.key});

  @override
  State<LinksScreen> createState() => _LinksScreenState();
}

class _LinksScreenState extends State<LinksScreen> {
  List<WebLink> _links = [];
  List<TeamForm> _team = [];
  final Map<String, int> _counts = {};
  final _url = TextEditingController();
  bool _loading = true;
  bool _admin = false;
  bool _teamBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<Map<String, int>> _countsFor(List<WebLink> l, List<TeamForm> t) async {
    final c = <String, int>{};
    for (final x in l) {
      c[x.id] = await WebRepo.countCaptures(x.id);
    }
    for (final x in t) {
      c['team_${x.id}'] = await WebRepo.countCaptures('team_${x.id}');
    }
    return c;
  }

  Future<void> _load() async {
    try {
      final l = await WebRepo.links();
      final t = await TeamForms.cached();
      final admin = await TeamForms.isAdmin();
      final c = await _countsFor(l, t);
      if (mounted) {
        setState(() {
          _links = l;
          _team = t;
          _admin = admin;
          _counts
            ..clear()
            ..addAll(c);
          _loading = false;
        });
      }
      _refreshTeam();
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      _snack('تعذر قراءة النماذج: $e');
    }
  }

  Future<void> _refreshTeam() async {
    if (_teamBusy) return;
    if (mounted) setState(() => _teamBusy = true);
    final fresh = await TeamForms.refresh();
    final c = await _countsFor(_links, fresh);
    if (mounted) {
      setState(() {
        _team = fresh;
        _counts
          ..clear()
          ..addAll(c);
        _teamBusy = false;
      });
    }
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final t = d?.text?.trim() ?? '';
    if (t.isNotEmpty && mounted) setState(() => _url.text = t);
  }

  Future<void> _openNew() async {
    final u = _url.text.trim();
    final uri = Uri.tryParse(u);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      _snack('الصق رابط النموذج كاملاً (يبدأ بـ https://)');
      return;
    }
    WebLink? l;
    for (final x in _links) {
      if (x.url == u) l = x;
    }
    l ??= WebLink(newId('w'), '${uri.host}${uri.path == '/' ? '' : uri.path}', u);
    await WebRepo.saveLink(l);
    _url.clear();
    await _open(l);
  }

  Future<void> _open(WebLink l) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => FormWebScreen(link: l)));
    _load();
  }

  WebLink _asLink(TeamForm t) => WebLink('team_${t.id}', t.name, t.url);

  Future<void> _export(WebLink l, bool xlsx) async {
    final caps = await WebRepo.captures(l.id);
    if (caps.isEmpty) {
      _snack('لا توجد إجابات محفوظة لهذا النموذج بعد');
      return;
    }
    try {
      final Uint8List? bytes = xlsx ? WebRepo.xlsx(caps) : WebRepo.csv(caps);
      if (bytes == null) throw Exception('تعذر إنشاء الملف');
      if (!mounted) return;
      await showExportSheet(
        context,
        baseName:
        '${l.name.replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')}_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}',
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

  Future<bool> _confirm(String title, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(title, style: GoogleFonts.cairo()),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('إلغاء', style: GoogleFonts.cairo())),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(yes, style: GoogleFonts.cairo(color: Colors.red))),
          ],
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _delete(WebLink l) async {
    if (!await _confirm('حذف هذا النموذج مع إجاباته المحفوظة؟', 'حذف')) return;
    await WebRepo.deleteLink(l.id);
    await _load();
  }

  // ---------------- وضع المسؤول ونماذج الفريق ----------------
  Future<String?> _ask(String title, String label,
      {String initial = '', bool secret = false}) async {
    final c = TextEditingController(text: initial);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(title, style: GoogleFonts.cairo()),
          content: TextField(
            controller: c,
            obscureText: secret,
            autofocus: true,
            decoration: InputDecoration(
                labelText: label, labelStyle: GoogleFonts.cairo()),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('إلغاء', style: GoogleFonts.cairo())),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('تأكيد',
                    style: GoogleFonts.cairo(fontWeight: FontWeight.w700))),
          ],
        ),
      ),
    );
    final v = c.text.trim();
    c.dispose();
    return (ok == true && v.isNotEmpty) ? v : null;
  }

  Future<void> _adminToggle() async {
    if (_admin) {
      await TeamForms.setAdminCode('');
      if (mounted) setState(() => _admin = false);
      _snack('تم إيقاف وضع المسؤول');
      return;
    }
    final code = await _ask('وضع المسؤول', 'كود المسؤول', secret: true);
    if (code == null) return;
    final err = await TeamForms.checkAdmin(code);
    if (err != null) {
      _snack(err);
      return;
    }
    await TeamForms.setAdminCode(code);
    if (mounted) setState(() => _admin = true);
    _snack('تم تفعيل وضع المسؤول');
  }

  Future<void> _publish(WebLink l) async {
    final name = await _ask('نشر للفريق', 'اسم النموذج', initial: l.name);
    if (name == null) return;
    final by = await VisitSync.loadVisitor();
    final err = await TeamForms.publish(
        TeamForm(id: newId('t'), name: name, url: l.url), by);
    if (err != null) {
      _snack(err);
      return;
    }
    _snack('تم النشر، بيظهر عند كل الفريق');
    await _refreshTeam();
  }

  Future<void> _removeTeam(TeamForm t) async {
    if (!await _confirm('إزالة "${t.name}" من نماذج الفريق؟', 'إزالة')) return;
    final err = await TeamForms.remove(t.id);
    if (err != null) {
      _snack(err);
      return;
    }
    await _refreshTeam();
  }

  Widget _head(String t, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Row(children: [
      Expanded(
        child: Text(t,
            style: GoogleFonts.cairo(
                fontSize: 15, fontWeight: FontWeight.w700)),
      ),
      if (trailing != null) trailing,
    ]),
  );

  Widget _tile({
    required String title,
    required int count,
    required VoidCallback onTap,
    required VoidCallback onExcel,
    IconData icon = Icons.link_rounded,
    List<Widget> extra = const [],
  }) =>
      Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
            color: Colors.white, borderRadius: BorderRadius.circular(16)),
        child: ListTile(
          onTap: onTap,
          leading: Icon(icon, color: AppColors.navy),
          title: Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
              GoogleFonts.cairo(fontWeight: FontWeight.w700, fontSize: 14)),
          subtitle: Text('$count إجابة محفوظة',
              style: GoogleFonts.cairo(fontSize: 11)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'تصدير Excel',
              icon: const Icon(Icons.table_chart_rounded, color: AppColors.navy),
              onPressed: onExcel,
            ),
            ...extra,
          ]),
        ),
      );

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
            if (_admin)
              Center(
                child: Container(
                  margin: const EdgeInsetsDirectional.only(end: 4),
                  padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                      color: AppColors.gold,
                      borderRadius: BorderRadius.circular(12)),
                  child: Text('مسؤول',
                      style: GoogleFonts.cairo(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.navyDark)),
                ),
              ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'admin') _adminToggle();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'admin',
                    child: Text(
                        _admin ? 'إيقاف وضع المسؤول' : 'وضع المسؤول',
                        style: GoogleFonts.cairo())),
              ],
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
          onRefresh: _refreshTeam,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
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
                    Text('الصق رابط النموذج',
                        style: GoogleFonts.cairo(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _url,
                      keyboardType: TextInputType.url,
                      onSubmitted: (_) => _openNew(),
                      decoration: InputDecoration(
                        hintText: 'https://ee.kobotoolbox.org/x/...',
                        filled: true,
                        fillColor: const Color(0xFFF4F6F9),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none),
                        suffixIcon: IconButton(
                          tooltip: 'لصق',
                          icon: const Icon(Icons.content_paste_rounded),
                          onPressed: _paste,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.gold,
                          foregroundColor: AppColors.navyDark,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16)),
                        ),
                        onPressed: _openNew,
                        icon: const Icon(Icons.open_in_new_rounded),
                        label: Text('فتح وتعبئة',
                            style: GoogleFonts.cairo(
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                ),
              ),
              _head('نماذج الفريق',
                  trailing: _teamBusy
                      ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                      : IconButton(
                      tooltip: 'تحديث',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: _refreshTeam)),
              if (_team.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                      _admin
                          ? 'لا توجد نماذج للفريق بعد. افتح نموذجاً من «نماذجي» وانشره للفريق من القائمة ⋮'
                          : 'لا توجد نماذج للفريق بعد. المسؤول هو اللي بينشرها.',
                      style: GoogleFonts.cairo(
                          fontSize: 12, color: AppColors.textMuted)),
                ),
              for (final t in _team)
                _tile(
                  title: t.name,
                  count: _counts['team_${t.id}'] ?? 0,
                  icon: Icons.groups_rounded,
                  onTap: () => _open(_asLink(t)),
                  onExcel: () => _export(_asLink(t), true),
                  extra: [
                    if (_admin)
                      IconButton(
                        tooltip: 'إزالة من الفريق',
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: Colors.red),
                        onPressed: () => _removeTeam(t),
                      ),
                  ],
                ),
              if (_links.isNotEmpty) _head('نماذجي'),
              for (final l in _links)
                _tile(
                  title: l.name,
                  count: _counts[l.id] ?? 0,
                  onTap: () => _open(l),
                  onExcel: () => _export(l, true),
                  extra: [
                    PopupMenuButton<String>(
                      onSelected: (v) {
                        if (v == 'csv') _export(l, false);
                        if (v == 'publish') _publish(l);
                        if (v == 'delete') _delete(l);
                      },
                      itemBuilder: (_) => [
                        if (_admin)
                          PopupMenuItem(
                              value: 'publish',
                              child: Text('نشر للفريق',
                                  style: GoogleFonts.cairo())),
                        PopupMenuItem(
                            value: 'csv',
                            child: Text('تصدير CSV',
                                style: GoogleFonts.cairo())),
                        PopupMenuItem(
                            value: 'delete',
                            child: Text('حذف',
                                style: GoogleFonts.cairo(
                                    color: Colors.red))),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================ فتح النموذج داخل التطبيق ============================
class FormWebScreen extends StatefulWidget {
  final WebLink link;
  const FormWebScreen({super.key, required this.link});

  @override
  State<FormWebScreen> createState() => _FormWebScreenState();
}

class _FormWebScreenState extends State<FormWebScreen> {
  late final WebViewController _c;
  int _progress = 0;
  int _saved = 0;

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('FieldProCapture', onMessageReceived: _onMsg)
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageStarted: (_) => _c.runJavaScript(kHookJs),
        onPageFinished: (_) => _c.runJavaScript(kHookJs),
      ))
      ..loadRequest(Uri.parse(widget.link.url));
    _count();
  }

  Future<void> _count() async {
    final n = await WebRepo.countCaptures(widget.link.id);
    if (mounted) setState(() => _saved = n);
  }

  Future<void> _onMsg(JavaScriptMessage m) async {
    try {
      final isNew = await WebRepo.saveCaptureXml(widget.link.id, m.message);
      await _count();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(isNew
              ? 'تم حفظ نسخة من إجابتك على الجهاز ($_saved)'
              : 'تم تحديث النسخة المحفوظة')));
    } catch (_) {}
  }

  Future<void> _openExternal() async {
    try {
      await launchUrl(Uri.parse(widget.link.url),
          mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _c.canGoBack()) {
          await _c.goBack();
        } else if (mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: AppColors.navy,
            foregroundColor: Colors.white,
            title: Text(widget.link.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.cairo(fontWeight: FontWeight.w700)),
            actions: [
              Center(
                child: Container(
                  margin: const EdgeInsetsDirectional.only(end: 4),
                  padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                      color: AppColors.gold,
                      borderRadius: BorderRadius.circular(12)),
                  child: Text('$_saved محفوظة',
                      style: GoogleFonts.cairo(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.navyDark)),
                ),
              ),
              IconButton(
                  tooltip: 'إعادة تحميل',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: () => _c.reload()),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'ext') _openExternal();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'ext',
                      child: Text('فتح بمتصفح الجهاز (بدون نسخة محلية)',
                          style: GoogleFonts.cairo())),
                ],
              ),
            ],
          ),
          body: Column(children: [
            if (_progress < 100) LinearProgressIndicator(value: _progress / 100),
            Expanded(child: WebViewWidget(controller: _c)),
          ]),
        ),
      ),
    );
  }
}