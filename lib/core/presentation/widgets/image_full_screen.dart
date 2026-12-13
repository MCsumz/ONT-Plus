import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/meal_detail/presentation/widgets/meal_placeholder.dart';

class ImageFullScreen extends StatefulWidget {
  static const fullScreenHeroTag = 'fullScreenTag';

  const ImageFullScreen({super.key});

  @override
  State<ImageFullScreen> createState() => _ImageFullScreenState();
}

class _ImageFullScreenState extends State<ImageFullScreen>
    with SingleTickerProviderStateMixin {
  late String imageUrl;
  String? localPath;

  /// How far a double-tap zooms in, and how far a pinch may go: far
  /// enough to read the small print on a package.
  static const doubleTapScale = 2.5;
  static const maxScale = 5.0;

  final _transform = TransformationController();
  late final AnimationController _zoom;
  Animation<Matrix4>? _zoomAnimation;
  Offset _doubleTapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _zoom = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    )..addListener(() => _transform.value = _zoomAnimation!.value);
  }

  @override
  void dispose() {
    _zoom.dispose();
    _transform.dispose();
    super.dispose();
  }

  /// Double-tap zooms in on the spot tapped, or back out when zoomed in.
  void _onDoubleTap() {
    final zoomedIn = _transform.value.getMaxScaleOnAxis() > 1.01;
    final Matrix4 target;
    if (zoomedIn) {
      target = Matrix4.identity();
    } else {
      final at = _doubleTapAt;
      target = Matrix4.identity()
        ..translateByDouble(
          -at.dx * (doubleTapScale - 1),
          -at.dy * (doubleTapScale - 1),
          0,
          1,
        )
        ..scaleByDouble(doubleTapScale, doubleTapScale, 1, 1);
    }
    _zoomAnimation = Matrix4Tween(
      begin: _transform.value,
      end: target,
    ).animate(CurveTween(curve: Curves.easeOutCubic).animate(_zoom));
    _zoom.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    final args =
        ModalRoute.of(context)?.settings.arguments as ImageFullScreenArguments;
    imageUrl = args.imageUrl;
    localPath = args.localPath;
    super.didChangeDependencies();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(elevation: 0, backgroundColor: Colors.transparent),
      body: GestureDetector(
        onDoubleTapDown: (details) => _doubleTapAt = details.localPosition,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _transform,
          maxScale: maxScale,
          child: Hero(
            tag: ImageFullScreen.fullScreenHeroTag,
            // Every picture is shown whole, to zoom into: a photo taken on the
            // phone and a database picture alike.
            child: localPath != null
                ? Image.file(
                    File(localPath!),
                    width: double.infinity,
                    height: double.infinity,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stack) =>
                        const MealPlaceholder(),
                  )
                : CachedNetworkImage(
                    width: double.infinity,
                    height: double.infinity,
                    cacheManager: locator<CacheManager>(),
                    imageUrl: imageUrl,
                    fit: BoxFit.contain,
                    placeholder: (context, string) => const MealPlaceholder(),
                    errorWidget: (context, url, error) =>
                        const MealPlaceholder(),
                  ),
          ),
        ),
      ),
    );
  }
}

class ImageFullScreenArguments {
  final String imageUrl;

  /// A photo stored on the phone, as an absolute path; shown instead of
  /// [imageUrl] when set.
  final String? localPath;

  ImageFullScreenArguments(this.imageUrl, {this.localPath});
}
