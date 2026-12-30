import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/file_export_helper.dart';
import '../theme/glass_theme.dart';
import 'glass_widgets.dart';

/// Displays a formatted WhatsApp-ready allocation notice with **Copy Text** and
/// **Share to WhatsApp** actions (built-in device share on Android, Web Share
/// or `wa.me` link on Web).
Future<void> showWhatsAppShareSheet(
  BuildContext context, {
  required String title,
  required String message,
  required bool isEarlyNotice,
  String subject = 'JC-BEST Allocation Update',
}) async {
  final controller = TextEditingController(text: message);

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: GlassPalette.surfaceDialog(ctx),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: GlassPalette.emerald.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.chat_rounded,
              size: 18,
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
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isEarlyNotice
                      ? 'Early notice (before 7:00 AM / upcoming day)'
                      : 'Day-of notice (upload existing or get updated sheet)',
                  style: TextStyle(
                    color: GlassPalette.inkMuted(ctx),
                    fontSize: 11,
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
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                GlassPill(
                  label: isEarlyNotice ? 'Before 7 AM Notice' : 'Day-of Update',
                  icon: isEarlyNotice
                      ? Icons.schedule_rounded
                      : Icons.notifications_active_rounded,
                  color: isEarlyNotice
                      ? GlassPalette.cyan
                      : GlassPalette.amber,
                  selected: true,
                  fontSize: 10.5,
                ),
                const GlassPill(
                  label: 'WhatsApp Formatted',
                  icon: Icons.check_circle_outline_rounded,
                  color: GlassPalette.emerald,
                  fontSize: 10.5,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: TextField(
                controller: controller,
                maxLines: null,
                minLines: 8,
                style: TextStyle(
                  color: GlassPalette.inkPrimary(ctx),
                  fontSize: 12.8,
                  height: 1.45,
                ),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: GlassPalette.subtleTileBg(ctx),
                  contentPadding: const EdgeInsets.all(12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: GlassPalette.subtleTileBorder(ctx),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: GlassPalette.subtleTileBorder(ctx),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'You can edit the message above before copying or sharing. Backend and Excel allocations are already updated.',
              style: TextStyle(
                color: GlassPalette.inkMuted(ctx),
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: controller.text));
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text('Copied! Ready to paste into WhatsApp.'),
                ),
              );
            }
          },
          icon: const Icon(Icons.copy_rounded, size: 17),
          label: const Text(
            'Copy Text',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: GlassPalette.emerald,
            foregroundColor: GlassPalette.bgDeep,
          ),
          onPressed: () async {
            final text = controller.text;
            await Clipboard.setData(ClipboardData(text: text));
            final status = await shareTextToWhatsApp(text, subject: subject);
            if (!ctx.mounted) return;
            if (status == 'clipboard' || status == 'unavailable') {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Share sheet unavailable — message copied to clipboard for WhatsApp.',
                  ),
                ),
              );
            }
          },
          icon: const Icon(Icons.share_rounded, size: 17),
          label: const Text(
            'Share to WhatsApp',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );

  controller.dispose();
}
