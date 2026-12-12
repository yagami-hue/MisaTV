/// 蜘蛛原生配置对话框（aowu / wex 的 Android 弹窗）在桌面端的映射模型。
///
/// 对话框由宿主把视图树序列化后经 stdout 事件推给 Dart（见 `ViewTree.java`），
/// Flutter 渲染后把点击 / 输入经 `cmd` 命令回传宿主。
library;

/// 视图树节点（只覆盖配置中心常用的 LinearLayout / TextView / EditText / Button）。
class SpiderDialogNode {
  const SpiderDialogNode({
    required this.id,
    required this.type,
    this.clickable = false,
    this.text = '',
    this.hint = '',
    this.color = 0xFF000000,
    this.size = 14,
    this.editable = false,
    this.checked = false,
    this.singleLine = false,
    this.maxLines = 1 << 30,
    this.orientation = 1,
    this.gravity = 0,
    this.children = const [],
  });

  final String id;
  final String type;
  final bool clickable;
  final String text;
  final String hint;
  final int color;
  final double size;
  final bool editable;
  final bool checked;
  final bool singleLine;
  final int maxLines;
  final int orientation;
  final int gravity;
  final List<SpiderDialogNode> children;

  bool get isText =>
      type == 'TextView' || type == 'Button' || type == 'EditText';

  factory SpiderDialogNode.fromJson(Map<String, dynamic> json) {
    final rawChildren = json['children'];
    return SpiderDialogNode(
      id: (json['id'] ?? '').toString(),
      type: (json['type'] ?? 'View').toString(),
      clickable: json['clickable'] == true,
      text: (json['text'] ?? '').toString(),
      hint: (json['hint'] ?? '').toString(),
      color: (json['color'] as num?)?.toInt() ?? 0xFF000000,
      size: (json['size'] as num?)?.toDouble() ?? 14,
      editable: json['editable'] == true,
      checked: json['checked'] == true,
      singleLine: json['singleLine'] == true,
      maxLines: (json['maxLines'] as num?)?.toInt() ?? (1 << 30),
      orientation: (json['orientation'] as num?)?.toInt() ?? 1,
      gravity: (json['gravity'] as num?)?.toInt() ?? 0,
      children: rawChildren is List
          ? [
              for (final child in rawChildren)
                if (child is Map)
                  SpiderDialogNode.fromJson(Map<String, dynamic>.from(child)),
            ]
          : const [],
    );
  }
}

/// 对话框底部按钮（对应 `AlertDialog` 的 positive / negative / neutral）。
class SpiderDialogButton {
  const SpiderDialogButton({required this.which, required this.text});

  final int which;
  final String text;

  factory SpiderDialogButton.fromJson(Map<String, dynamic> json) =>
      SpiderDialogButton(
        which: (json['which'] as num?)?.toInt() ?? -1,
        text: (json['text'] ?? '').toString(),
      );
}

/// 一次「对话框已显示」事件。
class SpiderDialogEvent {
  const SpiderDialogEvent({
    required this.id,
    this.title = '',
    this.message = '',
    this.cancelable = true,
    this.buttons = const [],
    this.tree,
    this.image = '',
  });

  final String id;
  final String title;
  final String message;
  final bool cancelable;
  final List<SpiderDialogButton> buttons;
  final SpiderDialogNode? tree;

  /// Embedded QR bitmap, base64 PNG when the original dialog contains an ImageView.
  final String image;

  factory SpiderDialogEvent.fromJson(Map<String, dynamic> json) {
    final rawButtons = json['buttons'];
    final rawTree = json['tree'];
    return SpiderDialogEvent(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      cancelable: json['cancelable'] != false,
      buttons: rawButtons is List
          ? [
              for (final b in rawButtons)
                if (b is Map)
                  SpiderDialogButton.fromJson(Map<String, dynamic>.from(b)),
            ]
          : const [],
      tree: rawTree is Map
          ? SpiderDialogNode.fromJson(Map<String, dynamic>.from(rawTree))
          : null,
      image: (json['image'] ?? '').toString(),
    );
  }
}

/// 回传宿主命令的句柄（点击 / 输入 / 按钮 / 关闭）。
abstract class SpiderDialogHost {
  Future<void> click(String nodeId);

  Future<void> input(String nodeId, String text);

  Future<void> check(String nodeId, bool checked);

  Future<void> button(int which);

  Future<void> dismiss(String dialogId);

  /// Cancel an Android dialog and notify its OnCancelListener before dismissing it.
  Future<void> cancel(String dialogId);
}
