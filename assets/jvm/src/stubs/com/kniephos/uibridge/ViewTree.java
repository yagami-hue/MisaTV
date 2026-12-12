package com.kniephos.uibridge;

import android.app.AlertDialog;
import android.app.Dialog;
import android.graphics.Bitmap;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.ByteArrayOutputStream;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * 把原生对话框的视图树序列化成 JSON，并维护「节点 id → View」「对话框 id → Dialog」注册表，
 * 让 Flutter 侧渲染后能把点击 / 输入回传到这里。
 *
 * <p>只覆盖配置中心常用的几种控件（LinearLayout / TextView / EditText / Button）；遇到
 * 其它 View 只上报类型与可点击性，子节点照常递归。点击是否可点通过反射读 {@code View} 的
 * 监听器字段判断（没有公开 getter）。
 */
public final class ViewTree {

    private ViewTree() {}

    private static final AtomicInteger SEQ = new AtomicInteger(0);
    private static final ConcurrentHashMap<String, View> NODES = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<String, Dialog> DIALOGS = new ConcurrentHashMap<>();
    private static final ConcurrentHashMap<String, List<String>> DIALOG_NODES = new ConcurrentHashMap<>();

    private static volatile Field clickField;
    private static volatile boolean clickFieldResolved;

    public static Dialog dialog(String id) {
        return id == null ? null : DIALOGS.get(id);
    }

    public static View node(String id) {
        return id == null ? null : NODES.get(id);
    }

    /** 已显示对话框的 id（dismiss 时反查用）。 */
    public static String idOf(Dialog dialog) {
        for (Map.Entry<String, Dialog> e : DIALOGS.entrySet()) {
            if (e.getValue() == dialog) return e.getKey();
        }
        return "";
    }

    public static void unregister(String id) {
        if (id == null) return;
        DIALOGS.remove(id);
        List<String> nodeIds = DIALOG_NODES.remove(id);
        if (nodeIds != null) for (String nodeId : nodeIds) NODES.remove(nodeId);
    }

    /** 序列化一个已显示的对话框（含标题 / 消息 / 按钮 / 内容视图树）。 */
    public static Map<String, Object> serialize(Dialog dialog) {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("ev", "dialog");
        String dlgId = "dlg" + SEQ.incrementAndGet();
        DIALOGS.put(dlgId, dialog);
        out.put("id", dlgId);
        out.put("title", str(dialog.getTitle()));
        out.put("cancelable", dialog.isCancelable());
        out.put("message", "");
        out.put("buttons", new ArrayList<Map<String, Object>>());
        if (dialog instanceof AlertDialog) {
            AlertDialog ad = (AlertDialog) dialog;
            out.put("message", str(ad.getMessage()));
            List<Map<String, Object>> buttons = new ArrayList<>();
            int[] whichs = {
                AlertDialog.BUTTON_POSITIVE,
                AlertDialog.BUTTON_NEGATIVE,
                AlertDialog.BUTTON_NEUTRAL,
            };
            for (int which : whichs) {
                CharSequence text = ad.getButtonText(which);
                if (text == null || text.length() == 0) continue;
                Map<String, Object> b = new LinkedHashMap<>();
                b.put("which", which);
                b.put("text", text.toString());
                buttons.add(b);
            }
            out.put("buttons", buttons);
        }
        View content = dialog.getContentView();
        if (content == null && dialog instanceof AlertDialog) {
            content = ((AlertDialog) dialog).getView();
        }
        List<String> nodeIds = new ArrayList<>();
        out.put("tree", content == null ? null : serializeView(content, nodeIds));
        DIALOG_NODES.put(dlgId, nodeIds);
        String image = imageOf(content);
        if (image != null) out.put("image", image);
        return out;
    }

    private static Map<String, Object> serializeView(View v, List<String> nodeIds) {
        Map<String, Object> m = new LinkedHashMap<>();
        String id = "n" + SEQ.incrementAndGet();
        NODES.put(id, v);
        nodeIds.add(id);
        m.put("id", id);
        m.put("type", typeOf(v));
        m.put("clickable", hasClickListener(v));
        if (v instanceof TextView) {
            TextView tv = (TextView) v;
            m.put("text", str(tv.getText()));
            m.put("hint", str(tv.getHint()));
            m.put("color", tv.getTextColor());
            m.put("size", tv.getTextSize());
            m.put("singleLine", tv.isSingleLine());
            m.put("maxLines", tv.getMaxLines());
            m.put("editable", v instanceof EditText);
            if (v instanceof android.widget.CompoundButton) {
                m.put("checked", ((android.widget.CompoundButton) v).isChecked());
            }
        }
        if (v instanceof LinearLayout) {
            LinearLayout ll = (LinearLayout) v;
            m.put("orientation", ll.getOrientation());
            m.put("gravity", ll.getGravity());
        }
        List<Map<String, Object>> children = new ArrayList<>();
        if (v instanceof ViewGroup) {
            ViewGroup vg = (ViewGroup) v;
            for (int i = 0; i < vg.getChildCount(); i++) {
                View child = vg.getChildAt(i);
                if (child != null) children.add(serializeView(child, nodeIds));
            }
        }
        m.put("children", children);
        return m;
    }

    /** Returns the first embedded bitmap as PNG so Flutter can display a native QR view. */
    private static String imageOf(View view) {
        if (view == null) return null;
        if (view instanceof ImageView) {
            Bitmap bitmap = ((ImageView) view).getBitmap();
            long pixels = bitmap == null ? 0L : (long) bitmap.getWidth() * bitmap.getHeight();
            if (bitmap != null && bitmap.getWidth() > 0 && bitmap.getHeight() > 0
                    && pixels <= 4L * 1024 * 1024) {
                try {
                    ByteArrayOutputStream png = new ByteArrayOutputStream();
                    if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, png)
                            && png.size() <= 4 * 1024 * 1024) {
                        return Base64.getEncoder().encodeToString(png.toByteArray());
                    }
                } catch (Throwable t) {
                    System.err.println("[SpiderHost] 二维码图像编码失败: " + t.getClass().getSimpleName());
                }
            }
        }
        if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) {
                String image = imageOf(group.getChildAt(i));
                if (image != null) return image;
            }
        }
        return null;
    }

    private static String typeOf(View v) {
        if (v instanceof EditText) return "EditText";
        if (v instanceof android.widget.Switch) return "Switch";
        if (v instanceof android.widget.CompoundButton) return "CompoundButton";
        if (v instanceof Button) return "Button";
        if (v instanceof TextView) return "TextView";
        if (v instanceof LinearLayout) return "LinearLayout";
        if (v instanceof ViewGroup) return "ViewGroup";
        return "View";
    }

    /** View 没有「是否设了点击监听器」的公开方法，反射读字段判断。 */
    private static boolean hasClickListener(View v) {
        Field f = resolveClickField();
        if (f == null) return false;
        try {
            return f.get(v) != null;
        } catch (Throwable t) {
            return false;
        }
    }

    private static Field resolveClickField() {
        if (clickFieldResolved) return clickField;
        synchronized (ViewTree.class) {
            if (clickFieldResolved) return clickField;
            for (String name : new String[] {"clickListener", "mOnClickListener", "onClickListener"}) {
                try {
                    Field f = View.class.getDeclaredField(name);
                    f.setAccessible(true);
                    clickField = f;
                    break;
                } catch (Throwable ignored) {
                    // 换下一个候选名
                }
            }
            clickFieldResolved = true;
            return clickField;
        }
    }

    private static String str(CharSequence cs) {
        return cs == null ? "" : cs.toString();
    }
}
