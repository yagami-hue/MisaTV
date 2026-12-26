import 'package:flutter/widgets.dart';

/// 只用已经完成布局的节点计算方向，过滤切页和滚动时未就绪的卡片。
Rect? tvFocusBounds(FocusNode node) {
  final box = node.context?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) {
    return null;
  }
  final rect = node.rect;
  return rect.isFinite ? rect : null;
}

/// 水平货架、网格和按钮组的列宽不同，按上下时先找相邻行，再对齐列。
/// 只在当前区域已布局的节点间移动，边界留给外层页面或滚动视图。
bool moveTvRow(FocusNode area, {required bool down}) {
  final current = primaryFocus;
  if (current == null || !area.hasFocus || current is FocusScopeNode) {
    return false;
  }
  final from = tvFocusBounds(current);
  if (from == null) return false;
  FocusNode? best;
  var row = double.infinity;
  var column = double.infinity;
  for (final node in area.traversalDescendants) {
    if (node == current || node is FocusScopeNode || node.hasFocus) continue;
    final rect = tvFocusBounds(node);
    if (rect == null) continue;
    final dy = (rect.center.dy - from.center.dy) * (down ? 1 : -1);
    if (dy < (from.height + rect.height) * .35) continue;
    final dx = (rect.center.dx - from.center.dx).abs();
    if (dy < row - 10 || ((dy - row).abs() <= 10 && dx < column)) {
      best = node;
      row = dy;
      column = dx;
    }
  }
  if (best == null) return false;
  // requestFocus 绕过了方向遍历。换行后不能让反向键退回上一行的旧焦点。
  final scope = current.nearestScope;
  if (scope != null) {
    FocusTraversalGroup.maybeOfNode(current)?.invalidateScopeData(scope);
  }
  best.requestFocus();
  Scrollable.ensureVisible(
    best.context!,
    alignmentPolicy: down
        ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
        : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  );
  return true;
}
