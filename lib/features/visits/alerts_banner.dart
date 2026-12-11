import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/database.dart';
import 'visit_models.dart';
import 'visits_screen.dart';

/// شريط تنبيهات بالرئيسية: مواقع بحالة عاجلة، ومواقع لم تُزَر منذ مدة
class AlertsBanner extends StatefulWidget {
  const AlertsBanner({super.key});

  @override
  State<AlertsBanner> createState() => _AlertsBannerState();
}

class _AlertsBannerState extends State<AlertsBanner> {
  static const overdueDays = 14;
  int _urgent = 0;
  int _overdue = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await AppDatabase.instance.getVisits();
      final latest = <String, Visit>{};
      for (final v in all) {
        final k = v.siteKey;
        if (k.isEmpty) continue;
        final cur = latest[k];
        if (cur == null || v.visitedAt.isAfter(cur.visitedAt)) latest[k] = v;
      }
      final now = DateTime.now();
      final urgent = latest.values.where((v) => v.status == 'urgent').length;
      final overdue = latest.values
          .where((v) => now.difference(v.visitedAt).inDays >= overdueDays)
          .length;
      if (mounted) {
        setState(() {
          _urgent = urgent;
          _overdue = overdue;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_urgent == 0 && _overdue == 0) return const SizedBox.shrink();
    final parts = <String>[
      if (_urgent > 0) '$_urgent موقع بحالة عاجلة',
      if (_overdue > 0) '$_overdue موقع لم يُزَر منذ $overdueDays يوماً',
    ];
    final color = _urgent > 0 ? Colors.red : Colors.orange;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const VisitsScreen())),
        child: Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: color.withOpacity(0.10),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withOpacity(0.4)),
          ),
          child: Row(children: [
            Icon(Icons.notifications_active_rounded, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text('تنبيهات: ${parts.join('  •  ')}',
                  style: GoogleFonts.cairo(
                      fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
            ),
            Icon(Icons.chevron_left_rounded, color: color),
          ]),
        ),
      ),
    );
  }
}