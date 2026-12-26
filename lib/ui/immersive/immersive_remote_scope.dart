import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/app_variant.dart';
import '../../services/tv_assist_host/tv_assist_navigation_intent.dart';
import 'immersive_widgets.dart' show ImmersiveCard;
import 'tv_vertical_focus.dart';

/// 根 Navigator 新开的详情页、弹窗不在首页的 Actions 树中。
/// 手机按键仅沿当前页面的焦点链传递，复用实体遥控器的处理逻辑。
class ImmersiveRemoteScope extends StatelessWidget {
  const ImmersiveRemoteScope({
    super.key,
    required this.child,
    this.onKeyEvent,
    this.onBack,
  });

  final Widget child;
  final FocusOnKeyEventCallback? onKeyEvent;
  final bool Function()? onBack;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: (root, event) {
      final result = onKeyEvent?.call(root, event) ?? KeyEventResult.ignored;
      if (!kMisaTv || result != KeyEventResult.ignored || event is KeyUpEvent) {
        return result;
      }
      final key = event.logicalKey;
      if (moveTvPosterColumn(root, key)) return KeyEventResult.handled;
      if (key != LogicalKeyboardKey.arrowDown &&
          key != LogicalKeyboardKey.arrowUp) {
        return result;
      }
      return moveTvRow(root, down: key == LogicalKeyboardKey.arrowDown)
          ? KeyEventResult.handled
          : result;
    },
    child: Builder(
      builder: (context) {
        final root = Focus.of(context, createDependency: false);
        return Actions(
          actions: {
            TvAssistNavigationIntent: CallbackAction<TvAssistNavigationIntent>(
              onInvoke: (intent) {
                final event = intent.keyEvent;
                final focus = primaryFocus;
                if (focus == null ||
                    !root.hasFocus ||
                    ModalRoute.isCurrentOf(context) != true) {
                  return false;
                }
                if (event == null) return onBack?.call() ?? false;
                for (final node in [focus, ...focus.ancestors]) {
                  final result = node.onKeyEvent?.call(node, event);
                  if (result != null && result != KeyEventResult.ignored) {
                    return true;
                  }
                  if (node == root) break;
                }
                // 标准按钮与默认方向遍历仍交给手机协助宿主。
                return false;
              },
            ),
          },
          child: child,
        );
      },
    ),
  );
}

/// 只在同一个海报网格的当前行内横移。列数随窗口变化，末行也可能不满。
bool moveTvPosterColumn(
  FocusNode area,
  LogicalKeyboardKey key, {
  VoidCallback? onLeftEdge,
}) {
  final right = key == LogicalKeyboardKey.arrowRight;
  if (!right && key != LogicalKeyboardKey.arrowLeft) return false;
  final current = primaryFocus;
  if (current == null || !area.hasFocus) return false;

  SliverGrid? posterGrid(FocusNode node) {
    final context = node.context;
    if (context == null ||
        context.findAncestorWidgetOfExactType<ImmersiveCard>() == null) {
      return null;
    }
    return context.findAncestorWidgetOfExactType<SliverGrid>();
  }

  final grid = posterGrid(current);
  if (grid == null) return false;
  final from = tvFocusBounds(current);
  if (from == null) return true;
  FocusNode? next;
  var nearest = double.infinity;
  for (final node in area.traversalDescendants) {
    if (node == current || posterGrid(node) != grid) continue;
    final rect = tvFocusBounds(node);
    if (rect == null || (rect.top - from.top).abs() > 1) continue;
    final dx = (rect.center.dx - from.center.dx) * (right ? 1 : -1);
    if (dx > 0 && dx < nearest) {
      nearest = dx;
      next = node;
    }
  }
  if (next == null && !right && onLeftEdge != null) {
    onLeftEdge();
    return true;
  }
  // 行尾也要消费按键，否则默认遍历可能选中其他行或翻页按钮。
  next?.requestFocus();
  (next ?? current).context?.findRenderObject()?.showOnScreen();
  return true;
}
