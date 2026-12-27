import 'dart:io';

import 'package:flutter/material.dart';
import 'package:opennutritracker/core/utils/image_decode_size.dart';
import 'package:opennutritracker/core/utils/user_image_storage.dart';

/// The user's own photo of a food as a small square in a list row.
/// [fallback] stands in while the photo loads and when its file is missing.
class UserPhotoThumbnail extends StatefulWidget {
  final String relativePath;
  final double size;
  final BorderRadius borderRadius;
  final Widget fallback;

  const UserPhotoThumbnail({
    super.key,
    required this.relativePath,
    required this.size,
    required this.borderRadius,
    required this.fallback,
  });

  @override
  State<UserPhotoThumbnail> createState() => _UserPhotoThumbnailState();
}

class _UserPhotoThumbnailState extends State<UserPhotoThumbnail> {
  // Resolved once, not on every rebuild of the row: a new future each
  // build would make the photo blink out and back.
  late Future<String> _path = UserImageStorage.absolutePath(
    widget.relativePath,
  );

  @override
  void didUpdateWidget(covariant UserPhotoThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.relativePath != widget.relativePath) {
      _path = UserImageStorage.absolutePath(widget.relativePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _path,
      builder: (context, snapshot) {
        final path = snapshot.data;
        if (path == null) return widget.fallback;
        return Image.file(
          File(path),
          width: widget.size,
          height: widget.size,
          fit: BoxFit.cover,
          cacheWidth: decodeWidthFor(context, widget.size),
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
              frame == null && !wasSynchronouslyLoaded
              ? widget.fallback
              : ClipRRect(borderRadius: widget.borderRadius, child: child),
          errorBuilder: (context, error, stack) => widget.fallback,
        );
      },
    );
  }
}
