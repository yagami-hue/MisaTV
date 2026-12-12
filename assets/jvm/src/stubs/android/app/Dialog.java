package android.app;

import android.content.Context;
import android.content.DialogInterface;
import android.view.View;

import com.kniephos.uibridge.UiBridge;

/**
 * 桌面端 Dialog stub。
 *
 * <p>原 stub 的 {@code show} / {@code dismiss} / {@code isShowing} 全是 no-op（isShowing 恒
 * false），且丢弃 contentView —— 对话框既不出现也无法被感知。这里保存真实状态与内容视图，
 * 并在 show / dismiss 时通知 {@link UiBridge}（由它序列化视图树并推给 Flutter 渲染）。
 */
public class Dialog implements DialogInterface {

    protected Context mContext;

    private CharSequence title;
    private View contentView;
    private boolean showing = false;
    private boolean cancelable = true;
    private OnDismissListener dismissListener;
    private OnCancelListener cancelListener;
    private final android.view.Window window = new android.view.Window();

    public Dialog(Context context) {
        mContext = context;
    }

    public void setTitle(CharSequence title) {
        this.title = title;
    }

    public void setTitle(int resid) {}

    public CharSequence getTitle() {
        return title;
    }

    public void setContentView(View view) {
        this.contentView = view;
    }

    public View getContentView() {
        return contentView;
    }

    public synchronized void show() {
        showing = true;
        UiBridge.dialogShown(this);
    }

    public void hide() {}

    public synchronized void dismiss() {
        if (!showing) return;
        showing = false;
        UiBridge.dialogDismissed(this);
        if (dismissListener != null) dismissListener.onDismiss(this);
    }

    public synchronized void cancel() {
        if (!showing) return;
        if (cancelListener != null) cancelListener.onCancel(this);
        dismiss();
    }

    public boolean isShowing() {
        return showing;
    }

    public void setOnDismissListener(OnDismissListener listener) {
        this.dismissListener = listener;
    }

    public void setOnCancelListener(OnCancelListener listener) {
        this.cancelListener = listener;
    }

    public void setCancelable(boolean cancelable) {
        this.cancelable = cancelable;
    }

    public boolean isCancelable() {
        return cancelable;
    }

    public Context getContext() {
        return mContext;
    }

    /** 桌面没有真实窗口，返回一个空壳供蜘蛛设置布局 / 背景 / 软键盘（全部空实现）。 */
    public android.view.Window getWindow() {
        return window;
    }
}
