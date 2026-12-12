package android.app;

import android.content.ComponentName;
import android.content.Context;
import android.view.Display;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;

/**
 * 桌面端 Activity stub。
 *
 * <p>原 stub 的 {@link #runOnUiThread} 是空实现 —— Runnable 被**静默丢弃**。TVBox 蜘蛛
 * 弹配置对话框的标准写法 {@code activity.runOnUiThread(() -> new AlertDialog.Builder(activity)...show())}
 * 会在第一行就整段作废。这里改为真正执行（同步内联）：桌面没有 UI 主线程，同步执行还能保证
 * action 调用在对话框交互完成前不返回，配合常驻宿主实现「弹窗 → 用户操作 → 继续」。
 */
public class Activity extends Context {

    private final Window window = new Window();
    private final Application application = new Application();
    private final WindowManager windowManager = new DesktopWindowManager();

    public Application getApplication() {
        return application;
    }

    public Activity() {}

    public void runOnUiThread(Runnable action) {
        if (action != null) action.run();
    }

    public void finish() {}

    public Window getWindow() {
        return window;
    }

    public WindowManager getWindowManager() {
        return windowManager;
    }

    @Override
    public Object getSystemService(String name) {
        return WINDOW_SERVICE.equals(name) ? windowManager : super.getSystemService(name);
    }

    public ComponentName getComponentName() {
        return new ComponentName("com.github.tvbox.osc", "com.github.tvbox.osc.Main");
    }

    public void requestPermissions(String[] permissions, int requestCode) {}

    // —— 加固壳配置中心弹对话框前的守卫 / 取视图等用到、原 stub 缺失的方法 ——

    /** 弹对话框前的标准守卫（`if (activity.isFinishing()) return;`）：桌面恒未结束。 */
    public boolean isFinishing() {
        return false;
    }

    public boolean isDestroyed() {
        return false;
    }

    public android.view.View findViewById(int id) {
        return null;
    }

    public void startActivity(android.content.Intent intent) {}

    /** 0 = PERMISSION_GRANTED：桌面不拦权限。 */
    public int checkSelfPermission(String permission) {
        return 0;
    }

    private static final class DesktopWindowManager implements WindowManager {
        private final Display display = new Display() {};

        @Override
        public Display getDefaultDisplay() {
            return display;
        }

        @Override
        public void addView(View view, View.LayoutParams params) {}

        @Override
        public void updateViewLayout(View view, View.LayoutParams params) {}

        @Override
        public void removeView(View view) {}

        @Override
        public void removeViewImmediate(View view) {}
    }
}
