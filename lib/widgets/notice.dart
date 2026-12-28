import 'package:flutter/material.dart';

import '../theme.dart';
import 'scene_icons.dart';

/// What a message is about, which its icon and colour tell.
enum NoticeKind {
  info('Information', SceneIcons.info, Color(0xFF7DB7FF)),
  success('Done', SceneIcons.checkCircle, Color(0xFF5FD38A)),
  warning('Attention', SceneIcons.warning, Color(0xFFFFC857)),
  error('Problem', SceneIcons.error, Color(0xFFFF6B6B));

  const NoticeKind(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

/// A short message to the user.
typedef Notice = ({String text, NoticeKind kind});

/// Tells the user something. Without a kind it is only information.
typedef Say = void Function(String text, [NoticeKind kind]);

OverlayEntry? _shown;

/// Shows a message at the top of the screen, in place of the one before. It
/// closes by itself. It is under the bar with Back and Export, which stay in
/// reach.
void showNotice(
  BuildContext context,
  String text, [
  NoticeKind kind = NoticeKind.info,
]) {
  final overlay = Navigator.maybeOf(context, rootNavigator: true)?.overlay;
  if (overlay == null) return;
  _close(_shown);
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _NoticeCard(
      key: ObjectKey(entry),
      text: text,
      kind: kind,
      onClosed: () => _close(entry),
    ),
  );
  _shown = entry;
  overlay.insert(entry);
}

void _close(OverlayEntry? entry) {
  if (entry == null || _shown != entry) return;
  _shown = null;
  entry
    ..remove()
    ..dispose();
}

class _NoticeCard extends StatefulWidget {
  const _NoticeCard({
    super.key,
    required this.text,
    required this.kind,
    required this.onClosed,
  });
  final String text;
  final NoticeKind kind;
  final VoidCallback onClosed;

  @override
  State<_NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends State<_NoticeCard>
    with TickerProviderStateMixin {
  late final _place = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );

  /// The time that is left, from 1 to 0. It must not get shorter where
  /// animations are turned off.
  late final _time = AnimationController(
    vsync: this,
    value: 1,
    duration: Duration(
      milliseconds: (2500 + widget.text.length * 50).clamp(4000, 10000),
    ),
    animationBehavior: AnimationBehavior.preserve,
  );
  var _leaves = false;

  @override
  void initState() {
    super.initState();
    _place.forward();
    _time.addStatusListener((status) {
      if (status.isDismissed) _leave();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Those who use a screen reader close it themselves.
    if (MediaQuery.accessibleNavigationOf(context)) {
      _time.stop();
    } else if (!_time.isAnimating && !_leaves) {
      _time.reverse();
    }
  }

  @override
  void dispose() {
    _place.dispose();
    _time.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    if (_leaves) return;
    _leaves = true;
    await _place.reverse().orCancel.onError<TickerCanceled>((_, _) {});
    if (mounted) widget.onClosed();
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final entering = CurvedAnimation(
      parent: _place,
      curve: Curves.easeOutCubic,
    );
    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, kToolbarHeight + 4, 12, 0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, -1.2),
                end: Offset.zero,
              ).animate(entering),
              child: FadeTransition(
                opacity: entering,
                child: Dismissible(
                  key: const ValueKey('notice'),
                  direction: DismissDirection.up,
                  onDismissed: (_) {
                    _leaves = true;
                    widget.onClosed();
                  },
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    child: Material(
                      color: const Color(0xFF23282D),
                      elevation: 8,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: kind.color.withValues(alpha: 0.5),
                        ),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          Icon(
                            kind.icon,
                            color: kind.color,
                            size: 22,
                            semanticLabel: kind.label,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                widget.text,
                                maxLines: 6,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          _closeButton(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// With a ring around it that shows how long the message still stays.
  Widget _closeButton() => IconButton(
    // A tooltip needs an overlay, and this is one itself.
    onPressed: _leave,
    icon: Stack(
      alignment: Alignment.center,
      children: [
        RepaintBoundary(
          child: SizedBox.square(
            dimension: 28,
            child: AnimatedBuilder(
              animation: _time,
              builder: (_, _) => ExcludeSemantics(
                child: CircularProgressIndicator(
                  value: _time.value,
                  strokeWidth: 2,
                  color: widget.kind.color,
                  backgroundColor: SceneColors.background,
                ),
              ),
            ),
          ),
        ),
        const Icon(SceneIcons.close, size: 14, semanticLabel: 'Close'),
      ],
    ),
  );
}
