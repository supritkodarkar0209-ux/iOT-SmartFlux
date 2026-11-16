
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

class StartupScreen extends StatefulWidget {
  final VoidCallback onFinished;

  const StartupScreen({
    super.key,
    required this.onFinished,
  });

  @override
  State<StartupScreen> createState() => _StartupScreenState();
}

class _StartupScreenState extends State<StartupScreen> {
  VideoPlayerController? _video;
  Timer? _fallbackTimer;
  bool _finished = false;

  @override
  void initState() {
    super.initState();

    // Never allow the intro to block the app indefinitely.
    _fallbackTimer = Timer(
      const Duration(seconds: 4),
      _finishStartup,
    );

    _initVideo();
  }

  Future<void> _initVideo() async {
    VideoPlayerController? controller;

    try {
      controller = VideoPlayerController.asset(
        'assets/video/smartflux_reveal.mp4',
      );

      await controller.initialize().timeout(
        const Duration(seconds: 3),
      );

      if (!mounted || _finished) {
        await controller.dispose();
        return;
      }

      _video = controller;

      controller.addListener(_checkVideoFinished);

      setState(() {});

      await controller.play();
    } catch (e) {
      if (controller != null) {
        await controller.dispose();
      }

      // If the video cannot load, the fallback timer
      // will still open the app.
      debugPrint('SmartFlux intro video unavailable: $e');
    }
  }

  void _checkVideoFinished() {
    final video = _video;

    if (video == null || !video.value.isInitialized) {
      return;
    }

    if (video.value.hasError) {
      _finishStartup();
      return;
    }

    if (video.value.duration > Duration.zero &&
        video.value.position >= video.value.duration) {
      _finishStartup();
    }
  }

  void _finishStartup() {
    if (_finished || !mounted) return;

    _finished = true;
    _fallbackTimer?.cancel();

    widget.onFinished();
  }

  @override
  void dispose() {
    _fallbackTimer?.cancel();
    _video?.removeListener(_checkVideoFinished);
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;

    return Scaffold(
      backgroundColor: const Color(0xFF0D080A),
      body: Center(
        child: video != null && video.value.isInitialized
            ? AspectRatio(
                aspectRatio: video.value.aspectRatio > 0
                    ? video.value.aspectRatio
                    : 16 / 9,
                child: VideoPlayer(video),
              )
            : const CircularProgressIndicator(
                color: Colors.white,
              ),
      ),
    );
  }
}
