import 'package:flutter/material.dart';
import '../theme/glass_theme.dart';

enum ExcelExportAction {
  download,
  shareWhatsApp,
}

/// Clean two-option dialog letting admins choose between **Download** or
/// **Share to WhatsApp** for any generated Excel workbook.
Future<ExcelExportAction?> showExcelShareDialog(
  BuildContext context, {
  required String title,
  String? subtitle,
}) async {
  return showDialog<ExcelExportAction>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: GlassPalette.surfaceDialog(ctx),
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: GlassPalette.emerald.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              Icons.table_view_rounded,
              size: 19,
              color: GlassPalette.accentInk(ctx, GlassPalette.emerald),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: GlassPalette.inkPrimary(ctx),
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (subtitle != null && subtitle.trim().isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: GlassPalette.inkMuted(ctx),
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(ctx).pop(),
            icon: Icon(
              Icons.close_rounded,
              color: GlassPalette.inkMuted(ctx),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ActionTile(
              icon: Icons.download_rounded,
              title: 'Download',
              subtitle: 'Save the .xlsx file to your device',
              color: GlassPalette.cyan,
              onTap: () => Navigator.of(ctx).pop(ExcelExportAction.download),
            ),
            const SizedBox(height: 10),
            _ActionTile(
              icon: Icons.chat_rounded,
              title: 'Share to WhatsApp',
              subtitle: 'Open share sheet to send the .xlsx file',
              color: GlassPalette.emerald,
              onTap: () =>
                  Navigator.of(ctx).pop(ExcelExportAction.shareWhatsApp),
            ),
          ],
        ),
      ),
    ),
  );
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = GlassPalette.accentInk(context, color);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: color.withValues(alpha: 0.10),
            border: Border.all(color: color.withValues(alpha: 0.34)),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: GlassPalette.inkPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: GlassPalette.inkMuted(context),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: GlassPalette.inkMuted(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
