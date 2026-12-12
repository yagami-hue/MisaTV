package android.view;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.util.AttributeSet;
import android.view.ViewTreeObserver;

/**
 * 桌面端 View stub。
 *
 * <p>在原 stub 基础上补齐加固壳配置中心（aowu / wex）搭建对话框时用到、但原 stub 缺失的
 * 方法（缩放 / 平移 / 滚动 / 焦点 / 系统 UI / 过度滚动等）。原有方法与字段全部保留，行为不变：
 * 状态袋 + 监听器存储 + {@code performClick} 真实派发。
 */
public class View implements LegacyViewLayoutParams {

    public static final int VISIBLE = 0;
    public static final int INVISIBLE = 4;
    public static final int GONE = 8;
    public static final int MEASURED_SIZE_MASK = 0x00ffffff;
    public static final int MEASURED_STATE_MASK = 0xff000000;
    public static final int MEASURE_SPEC_UNSPECIFIED = 0;
    public static final int MEASURE_SPEC_EXACTLY = 0x40000000;
    public static final int MEASURE_SPEC_AT_MOST = 0x80000000;
    public static final int FOCUSABLE = 0x00000001;
    public static final int CLICKABLE = 0x00000002;
    public static final int ENABLED = 0x00000004;
    public static final int FOCUSED = 0x00000008;
    public static final int SELECTED = 0x00000010;
    public static final int SCROLLBAR_POSITION_DEFAULT = 0;
    public static final int TEXT_ALIGNMENT_INHERIT = 0;
    public static final int TEXT_ALIGNMENT_GRAVITY = 1;
    public static final int TEXT_ALIGNMENT_TEXT_START = 2;
    public static final int TEXT_ALIGNMENT_TEXT_END = 3;
    public static final int TEXT_ALIGNMENT_CENTER = 4;
    public static final int TEXT_ALIGNMENT_VIEW_START = 5;
    public static final int TEXT_ALIGNMENT_VIEW_END = 6;
    public static final int NO_ID = -1;

    public interface OnClickListener {
        void onClick(View v);
    }

    public interface OnLongClickListener {
        boolean onLongClick(View v);
    }

    public interface OnFocusChangeListener {
        void onFocusChange(View v, boolean hasFocus);
    }

    public interface OnTouchListener {
        boolean onTouch(View v, MotionEvent event);
    }

    public interface OnKeyListener {
        boolean onKey(View v, int keyCode, KeyEvent event);
    }

    public static class LayoutParams {
        public static final int MATCH_PARENT = -1;
        public static final int FILL_PARENT = -1;
        public static final int WRAP_CONTENT = -2;

        public int width;
        public int height;

        public LayoutParams(int width, int height) {
            this.width = width;
            this.height = height;
        }

        public LayoutParams(Context c, AttributeSet attrs) {
            this(0, 0);
        }

        public LayoutParams(LayoutParams source) {
            this(source == null ? 0 : source.width, source == null ? 0 : source.height);
        }

        public void setBaseAttributes(Object a, int width, int height) {
            this.width = width;
            this.height = height;
        }
    }

    private Context context;
    private int visibility = VISIBLE;
    private int id = NO_ID;
    private Object tag;
    private OnClickListener clickListener;
    private OnLongClickListener longClickListener;
    private OnFocusChangeListener focusChangeListener;
    private OnTouchListener touchListener;
    private int width;
    private int height;
    private int paddingLeft;
    private int paddingTop;
    private int paddingRight;
    private int paddingBottom;
    private float alpha = 1.0f;
    private boolean enabled = true;
    private boolean clickable = false;
    private boolean focusable = false;
    private boolean selected = false;
    private ViewParent parent;
    private ViewGroup.LayoutParams layoutParams;
    private final ViewTreeObserver viewTreeObserver = new ViewTreeObserver();

    public ViewTreeObserver getViewTreeObserver() {
        return viewTreeObserver;
    }

    protected View() {}

    public View(Context context) {
        this.context = context;
    }

    public View(Context context, AttributeSet attrs) {
        this.context = context;
    }

    public View(Context context, AttributeSet attrs, int defStyleAttr) {
        this.context = context;
    }

    public Context getContext() {
        return context;
    }

    public int getId() {
        return id;
    }

    public void setId(int id) {
        this.id = id;
    }

    public Object getTag() {
        return tag;
    }

    public void setTag(Object tag) {
        this.tag = tag;
    }

    public Object getTag(int key) {
        return null;
    }

    public void setTag(int key, Object tag) {}

    public int getVisibility() {
        return visibility;
    }

    public void setVisibility(int visibility) {
        this.visibility = visibility;
    }

    public boolean isShown() {
        return visibility == VISIBLE;
    }

    public int getWidth() {
        return width;
    }

    public int getHeight() {
        return height;
    }

    public int getMeasuredWidth() {
        return width;
    }

    public int getMeasuredHeight() {
        return height;
    }

    public void setMinimumWidth(int minWidth) {}

    public void setMinimumHeight(int minHeight) {}

    public void getLocationOnScreen(int[] location) {
        if (location != null && location.length >= 2) {
            location[0] = 0;
            location[1] = 0;
        }
    }

    public void getLocationInWindow(int[] location) {
        getLocationOnScreen(location);
    }

    public void getHitRect(Rect rect) {
        if (rect != null) rect.set(0, 0, width, height);
    }

    public void getDrawingRect(Rect rect) {
        getHitRect(rect);
    }

    public int getPaddingLeft() {
        return paddingLeft;
    }

    public int getPaddingTop() {
        return paddingTop;
    }

    public int getPaddingRight() {
        return paddingRight;
    }

    public int getPaddingBottom() {
        return paddingBottom;
    }

    public void setPadding(int left, int top, int right, int bottom) {
        paddingLeft = left;
        paddingTop = top;
        paddingRight = right;
        paddingBottom = bottom;
    }

    public float getAlpha() {
        return alpha;
    }

    public void setAlpha(float alpha) {
        this.alpha = alpha;
    }

    public boolean isEnabled() {
        return enabled;
    }

    public void setEnabled(boolean enabled) {
        this.enabled = enabled;
    }

    public boolean isClickable() {
        return clickable;
    }

    public void setClickable(boolean clickable) {
        this.clickable = clickable;
    }

    public boolean isFocusable() {
        return focusable;
    }

    public void setFocusable(boolean focusable) {
        this.focusable = focusable;
    }

    public boolean isSelected() {
        return selected;
    }

    public void setSelected(boolean selected) {
        this.selected = selected;
    }

    public boolean isFocused() {
        return false;
    }

    public boolean requestFocus() {
        return false;
    }

    public void setBackgroundColor(int color) {}

    public void setBackground(Drawable background) {}

    public void setBackgroundDrawable(Drawable background) {}

    public Drawable getBackground() {
        return null;
    }

    public void setBackgroundResource(int resid) {}

    /** Android's descriptor returns ViewGroup.LayoutParams. */
    public ViewGroup.LayoutParams getLayoutParams() {
        return layoutParams;
    }

    public void setLayoutParams(LayoutParams params) {
        this.layoutParams = params == null
            ? null
            : params instanceof ViewGroup.LayoutParams
                ? (ViewGroup.LayoutParams) params
                : new ViewGroup.LayoutParams(params);
    }

    /** Android's descriptor is needed by payloads that pass ViewGroup.LayoutParams directly. */
    public void setLayoutParams(ViewGroup.LayoutParams params) {
        this.layoutParams = params;
    }

    public ViewParent getParent() {
        return parent;
    }

    public void setOnClickListener(OnClickListener l) {
        clickListener = l;
    }

    public void setOnLongClickListener(OnLongClickListener l) {
        longClickListener = l;
    }

    public void setOnFocusChangeListener(OnFocusChangeListener l) {
        focusChangeListener = l;
    }

    public void setOnTouchListener(OnTouchListener l) {
        touchListener = l;
    }

    public boolean performClick() {
        if (clickListener == null) return false;
        clickListener.onClick(this);
        return true;
    }

    public boolean performLongClick() {
        if (longClickListener == null) return false;
        return longClickListener.onLongClick(this);
    }

    public void layout(int l, int t, int r, int b) {}

    public final void measure(int widthMeasureSpec, int heightMeasureSpec) {}

    public void draw(Canvas canvas) {}

    public void invalidate() {}

    public void postInvalidate() {}

    public boolean post(Runnable action) {
        if (action != null) action.run();
        return true;
    }

    public boolean postDelayed(Runnable action, long delayMillis) {
        if (action != null) action.run();
        return true;
    }

    public void setOnKeyListener(OnKeyListener l) {}

    public void bringToFront() {}

    public void requestLayout() {}

    public void setFocusableInTouchMode(boolean focusableInTouchMode) {}

    public void setDescendantFocusability(int descendantFocusability) {}

    public void setSoundEffectsEnabled(boolean soundEffectsEnabled) {}

    public void setContentDescription(CharSequence contentDescription) {}

    public CharSequence getContentDescription() {
        return null;
    }

    public void sendAccessibilityEvent(int eventType) {}

    // —— 以下为加固壳配置中心用到、原 stub 缺失的方法 ——

    public void clearFocus() {}

    public View findViewWithTag(Object tag) {
        return null;
    }

    public int getLeft() {
        return 0;
    }

    public int getTop() {
        return 0;
    }

    public int getRight() {
        return width;
    }

    public int getBottom() {
        return height;
    }

    public WindowInsets getRootWindowInsets() {
        return null;
    }

    public float getScaleX() {
        return 1f;
    }

    public float getScaleY() {
        return 1f;
    }

    public int getScrollX() {
        return 0;
    }

    public int getScrollY() {
        return 0;
    }

    public int getSystemUiVisibility() {
        return 0;
    }

    public float getTranslationY() {
        return 0f;
    }

    public android.os.IBinder getWindowToken() {
        return null;
    }

    public void getWindowVisibleDisplayFrame(Rect displayFrame) {
        if (displayFrame != null) displayFrame.set(0, 0, width, height);
    }

    public boolean isFocusableInTouchMode() {
        return false;
    }

    public void setElevation(float elevation) {}

    public void setFitsSystemWindows(boolean fitSystemWindows) {}

    public void setHorizontalScrollBarEnabled(boolean horizontalScrollBarEnabled) {}

    public void setLayerType(int layerType, Object paint) {}

    public void setOverScrollMode(int overScrollMode) {}

    public void setPivotX(float pivotX) {}

    public void setPivotY(float pivotY) {}

    public void setScaleX(float scaleX) {}

    public void setScaleY(float scaleY) {}

    public void setSystemUiVisibility(int systemUiVisibility) {}

    public void setTranslationY(float translationY) {}

    public void setVerticalScrollBarEnabled(boolean verticalScrollBarEnabled) {}
}
