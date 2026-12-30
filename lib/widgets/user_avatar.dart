import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/phase2_models.dart';
import '../theme/glass_theme.dart';

Uint8List? _tryDecodeDataImage(String raw) {
  if (!raw.startsWith('data:image/')) return null;
  final commaIdx = raw.indexOf(',');
  if (commaIdx == -1) return null;
  try {
    return base64Decode(raw.substring(commaIdx + 1));
  } catch (_) {
    return null;
  }
}

/// Shared circular avatar widget displaying the user's synced Compliance
/// profile picture from Backblaze B2 (signed URL or inline data URL), falling
/// back cleanly to initials.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    this.user,
    this.imageUrl,
    this.size = 40,
    this.gradientColors,
    this.onTap,
    this.showCameraBadge = false,
    this.isUploading = false,
  });

  final UserProfile? user;
  final String? imageUrl;
  final double size;
  final List<Color>? gradientColors;
  final VoidCallback? onTap;
  final bool showCameraBadge;
  final bool isUploading;

  @override
  Widget build(BuildContext context) {
    final name = (user?.fullName ?? '').trim();
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'U';
    final url = (imageUrl ?? '').trim();
    final colors = gradientColors ?? const [GlassPalette.cyan, GlassPalette.violet];

    Widget fallback() => Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: Center(
            child: Text(
              initial,
              style: TextStyle(
                fontSize: (size * 0.42).clamp(11.0, 28.0),
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        );

    final dataBytes = _tryDecodeDataImage(url);
    Widget avatarImage;
    if (dataBytes != null) {
      avatarImage = Image.memory(
        dataBytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback(),
      );
    } else if (url.isNotEmpty) {
      avatarImage = Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => fallback(),
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return fallback();
        },
      );
    } else {
      avatarImage = fallback();
    }

    Widget avatarCore = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: avatarImage,
      ),
    );

    if (isUploading) {
      avatarCore = Stack(
        alignment: Alignment.center,
        children: [
          avatarCore,
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.black.withValues(alpha: 0.48),
            ),
            child: Center(
              child: SizedBox(
                width: size * 0.4,
                height: size * 0.4,
                child: const CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (showCameraBadge) {
      final badgeSize = (size * 0.36).clamp(18.0, 26.0);
      avatarCore = SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            avatarCore,
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: GlassPalette.cyan,
                  border: Border.all(
                    color: GlassPalette.surfaceDialog(context),
                    width: 2,
                  ),
                ),
                child: Icon(
                  Icons.camera_alt_rounded,
                  size: badgeSize * 0.54,
                  color: GlassPalette.bgDeep,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (onTap == null) return avatarCore;
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: isUploading ? null : onTap,
      child: avatarCore,
    );
  }
}
