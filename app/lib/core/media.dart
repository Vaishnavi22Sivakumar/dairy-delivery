import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// A muted, looping background video from the app's assets.
/// Shows the poster image at once and cross-fades to the video when it is ready,
/// so slow devices and the web never show a black box.
class LoopVideo extends StatefulWidget {
  const LoopVideo(this.name, {super.key, this.playing = true, this.fit = BoxFit.cover});

  /// File name without extension under assets/media (both .mp4 and .jpg exist).
  final String name;
  final bool playing;
  final BoxFit fit;

  @override
  State<LoopVideo> createState() => _LoopVideoState();
}

class _LoopVideoState extends State<LoopVideo> {
  late final VideoPlayerController _c = VideoPlayerController.asset(
    'assets/media/${widget.name}.mp4',
    videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
  );
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) async {
      if (!mounted) return;
      await _c.setVolume(0);
      await _c.setLooping(true);
      if (widget.playing) await _c.play();
      if (mounted) setState(() => _ready = true);
    }).catchError((_) {
      // Keep the poster if the platform cannot play the video.
    });
  }

  @override
  void didUpdateWidget(LoopVideo old) {
    super.didUpdateWidget(old);
    if (!_ready || old.playing == widget.playing) return;
    if (widget.playing) {
      _c.seekTo(Duration.zero);
      _c.play();
    } else {
      _c.pause();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      Image.asset('assets/media/${widget.name}.jpg', fit: widget.fit, gaplessPlayback: true),
      AnimatedOpacity(
        opacity: _ready ? 1 : 0,
        duration: const Duration(milliseconds: 600),
        child: _ready
            ? FittedBox(
                fit: widget.fit,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(width: _c.value.size.width, height: _c.value.size.height, child: VideoPlayer(_c)),
              )
            : const SizedBox.shrink(),
      ),
    ]);
  }
}
