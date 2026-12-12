package android.view;

import android.animation.LayoutTransition;
import android.content.Context;
import android.graphics.Point;
import android.graphics.Rect;
import android.util.AttributeSet;

import java.util.ArrayList;
import java.util.List;

/**
 * 桌面端 ViewGroup stub。
 *
 * <p>原 stub 的 {@code addView} / {@code getChildAt} / {@code getChildCount} 全是 no-op
 * （子视图直接蒸发），且 {@code addView(View, ViewGroup.LayoutParams)} 这个真实 Android
 * 签名根本不存在 —— 蜘蛛（aowu 的 {@code AiBot} 等）搭配置对话框时用的是
 * {@code addView(View, ViewGroup.LayoutParams)}，一调就 {@code NoSuchMethodError}。
 * 这里真正保存子视图，并补齐 {@code ViewGroup.LayoutParams} 重载。
 */
public class ViewGroup extends View implements ViewParent {

    public static final int FOCUS_BEFORE_DESCENDANTS = 0x10000;
    public static final int FOCUS_AFTER_DESCENDANTS = 0x20000;
    public static final int FOCUS_BLOCK_DESCENDANTS = 0x30000;
    public static final int PERSISTENT_NO_CACHE = 0x0;
    public static final int PERSISTENT_ANIMATION_CACHE = 0x1;
    public static final int PERSISTENT_SCROLLING_CACHE = 0x2;
    public static final int PERSISTENT_ALL_CACHES = 0x3;

    /** 真实 Android 里 ViewGroup.LayoutParams 是布局参数的基类；这里继承 View.LayoutParams 兼容旧 stub。 */
    public static class LayoutParams extends View.LayoutParams {
        public LayoutParams(int width, int height) {
            super(width, height);
        }

        public LayoutParams(Context context, AttributeSet attrs) {
            super(context, attrs);
        }

        public LayoutParams(View.LayoutParams source) {
            super(source);
        }
    }

    /** Android-compatible margin params used by FrameLayout-based QR dialogs. */
    public static class MarginLayoutParams extends LayoutParams {
        private static final int UNDEFINED_MARGIN = Integer.MIN_VALUE;

        public int leftMargin;
        public int topMargin;
        public int rightMargin;
        public int bottomMargin;
        private int startMargin = UNDEFINED_MARGIN;
        private int endMargin = UNDEFINED_MARGIN;

        public MarginLayoutParams(int width, int height) {
            super(width, height);
        }

        public MarginLayoutParams(Context context, AttributeSet attrs) {
            super(context, attrs);
        }

        public MarginLayoutParams(ViewGroup.LayoutParams source) {
            super(source);
            if (source instanceof MarginLayoutParams) {
                MarginLayoutParams margins = (MarginLayoutParams) source;
                leftMargin = margins.leftMargin;
                topMargin = margins.topMargin;
                rightMargin = margins.rightMargin;
                bottomMargin = margins.bottomMargin;
                startMargin = margins.startMargin;
                endMargin = margins.endMargin;
            }
        }

        public MarginLayoutParams(View.LayoutParams source) {
            super(source);
        }

        public MarginLayoutParams(MarginLayoutParams source) {
            super(source);
            leftMargin = source.leftMargin;
            topMargin = source.topMargin;
            rightMargin = source.rightMargin;
            bottomMargin = source.bottomMargin;
            startMargin = source.startMargin;
            endMargin = source.endMargin;
        }

        public void setMargins(int left, int top, int right, int bottom) {
            leftMargin = left;
            topMargin = top;
            rightMargin = right;
            bottomMargin = bottom;
        }

        public void setMarginStart(int start) {
            startMargin = start;
        }

        public int getMarginStart() {
            return startMargin == UNDEFINED_MARGIN ? leftMargin : startMargin;
        }

        public void setMarginEnd(int end) {
            endMargin = end;
        }

        public int getMarginEnd() {
            return endMargin == UNDEFINED_MARGIN ? rightMargin : endMargin;
        }

        public boolean isMarginRelative() {
            return startMargin != UNDEFINED_MARGIN || endMargin != UNDEFINED_MARGIN;
        }

        public void resolveLayoutDirection(int layoutDirection) {
            // Desktop has no RTL layout pass; preserve values for callers without rewriting margins.
        }
    }

    public interface OnHierarchyChangeListener {
        void onChildViewAdded(View parent, View child);

        void onChildViewRemoved(View parent, View child);
    }

    private final List<View> children = new ArrayList<>();

    public ViewGroup(Context context) {
        super(context);
    }

    public ViewGroup(Context context, AttributeSet attrs) {
        super(context, attrs);
    }

    public ViewGroup(Context context, AttributeSet attrs, int defStyleAttr) {
        super(context, attrs, defStyleAttr);
    }

    public void addView(View child) {
        if (child != null) children.add(child);
    }

    public void addView(View child, int index) {
        if (child == null) return;
        if (index < 0 || index > children.size()) children.add(child);
        else children.add(index, child);
    }

    public void addView(View child, int width, int height) {
        addView(child);
    }

    public void addView(View child, View.LayoutParams params) {
        addView(child);
    }

    public void addView(View child, int index, View.LayoutParams params) {
        addView(child, index);
    }

    // 真实 Android 签名：蜘蛛普遍用这个重载（aowu AiBot 即是）。
    public void addView(View child, LayoutParams params) {
        addView(child);
    }

    public void addView(View child, int index, LayoutParams params) {
        addView(child, index);
    }

    public void removeView(View child) {
        children.remove(child);
    }

    public void removeViewAt(int index) {
        if (index >= 0 && index < children.size()) children.remove(index);
    }

    public void removeAllViews() {
        children.clear();
    }

    public void removeAllViewsInLayout() {
        children.clear();
    }

    public void removeViews(int start, int count) {
        for (int i = 0; i < count; i++) removeViewAt(start);
    }

    public View getChildAt(int index) {
        return (index >= 0 && index < children.size()) ? children.get(index) : null;
    }

    public int getChildCount() {
        return children.size();
    }

    public int indexOfChild(View child) {
        return children.indexOf(child);
    }

    public void removeViewInLayout(View child) {
        children.remove(child);
    }

    public void setClipChildren(boolean clipChildren) {}

    public void setClipToPadding(boolean clipToPadding) {}

    public void setDescendantFocusability(int mode) {}

    public void setOnHierarchyChangeListener(OnHierarchyChangeListener listener) {}

    public void setLayoutTransition(LayoutTransition transition) {}

    public ViewParent getParent() {
        return null;
    }

    public boolean isLayoutRequested() {
        return false;
    }

    public void requestDisallowInterceptTouchEvent(boolean disallowIntercept) {}

    public void invalidateChild(View child, Rect dirty) {}

    public ViewParent invalidateChildInParent(int[] location, Rect dirty) {
        return null;
    }

    public boolean getChildVisibleRect(View child, Rect r, Point offset) {
        return false;
    }

    public void bringChildToFront(View child) {}

    public boolean showContextMenuForChild(View child) {
        return false;
    }

    public void createContextMenu(ContextMenu menu) {}

    public void focusableViewAvailable(View v) {}

    public boolean canResolveLayoutDirection() {
        return false;
    }

    public void requestChildFocus(View child, View focused) {}

    public void clearChildFocus(View child) {}

    public View focusSearch(View focused, int direction) {
        return null;
    }

    public void childHasTransientStateChanged(View child, boolean hasTransientState) {}

    public void measureChild(View child, int parentWidthMeasureSpec, int parentHeightMeasureSpec) {}

    public void measureChildren(int widthMeasureSpec, int heightMeasureSpec) {}

    public void setPadding(int left, int top, int right, int bottom) {
        super.setPadding(left, top, right, bottom);
    }
}
