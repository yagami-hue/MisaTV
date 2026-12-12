import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../models/spider_dialog.dart';

/// 渲染蜘蛛原生配置对话框（视图树 → Flutter 组件），把点击 / 输入回传宿主。
///
/// aowu / wex 的配置中心是原生 Android 弹窗，桌面端由 stub 捕获视图树后经事件推过来；
/// 这里把 LinearLayout / TextView / EditText / Button 映射成对应组件，用户操作经
/// [SpiderDialogHost] 回传宿主，宿主的 `performClick()` / `setText()` 继续跑蜘蛛逻辑。
Future<void> showSpiderDialog(
  BuildContext context,
  SpiderDialogEvent event,
  SpiderDialogHost host,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: event.cancelable,
    builder: (ctx) => _SpiderDialogView(event: event, host: host),
  );
}

/// Builds the shared dialog body for a presenter that owns route dismissal itself.
Widget buildSpiderDialogView(
  SpiderDialogEvent event,
  SpiderDialogHost host, {
  Future<void> Function()? onClose,
}) => _SpiderDialogView(event: event, host: host, onClose: onClose);

class _SpiderDialogView extends StatelessWidget {
  const _SpiderDialogView({
    required this.event,
    required this.host,
    this.onClose,
  });

  final SpiderDialogEvent event;
  final SpiderDialogHost host;
  final Future<void> Function()? onClose;

  @override
  Widget build(BuildContext context) {
    final content = event.image.isNotEmpty
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(10),
                child: Image.memory(
                  base64Decode(event.image),
                  width: 250,
                  height: 250,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                  gaplessPlayback: true,
                ),
              ),
              if (event.message.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(event.message, textAlign: TextAlign.center),
              ],
            ],
          )
        : (event.tree != null
              ? _buildNode(context, event.tree!)
              : (event.message.isEmpty
                    ? const SizedBox.shrink()
                    : Text(event.message)));
    final title = event.title.isEmpty
        ? (event.image.isNotEmpty ? '网盘扫码登录' : '')
        : event.title;
    return PopScope<Object?>(
      canPop: onClose == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && onClose != null) unawaited(onClose!());
      },
      child: AlertDialog(
        title: title.isEmpty && onClose == null
            ? null
            : Row(
                children: [
                  if (title.isNotEmpty) Expanded(child: Text(title)),
                  if (onClose != null)
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => unawaited(onClose!()),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                ],
              ),
        content: SingleChildScrollView(child: content),
        actions: [
          for (final b in event.buttons)
            TextButton(
              onPressed: () async {
                // 对话框按钮（确定 / 取消）：回传后关闭本层；蜘蛛若再弹窗会作为新事件到来。
                await host.button(b.which);
                if (onClose == null && context.mounted) {
                  Navigator.of(context).maybePop();
                }
              },
              child: Text(b.text),
            ),
        ],
      ),
    );
  }

  Widget _buildNode(BuildContext context, SpiderDialogNode node) {
    if (node.type == 'EditText') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextFormField(
          initialValue: node.text,
          decoration: InputDecoration(
            hintText: node.hint,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          maxLines: node.singleLine ? 1 : null,
          onChanged: (value) => host.input(node.id, value),
        ),
      );
    }

    // 开关（网盘开关 / 线路开关等）：文字 + Switch，切换回传宿主 setChecked。
    if (node.type == 'Switch' || node.type == 'CompoundButton') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (node.text.isNotEmpty) Flexible(child: Text(node.text)),
            const SizedBox(width: 8),
            Switch(
              value: node.checked,
              onChanged: (value) => host.check(node.id, value),
            ),
          ],
        ),
      );
    }

    Widget child;
    if (node.isText) {
      child = Text(
        node.text.isEmpty ? node.hint : node.text,
        style: TextStyle(fontSize: node.size, color: Color(node.color)),
      );
    } else {
      final children = [for (final c in node.children) _buildNode(context, c)];
      child = node.orientation == 0
          ? Row(mainAxisSize: MainAxisSize.min, children: children)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            );
    }

    if (!node.clickable) return child;
    return InkWell(
      onTap: () => host.click(node.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: child,
      ),
    );
  }
}
