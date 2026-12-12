package android.os;

/** Minimal Looper identity for desktop payloads that select a callback thread. */
public class Looper {
    private static final Looper MAIN = new Looper();
    private final Thread thread = Thread.currentThread();

    public static Looper getMainLooper() {
        return MAIN;
    }

    public static Looper myLooper() {
        return !Boolean.getBoolean("misatv.spider.playbackScanDialogs")
                || Thread.currentThread() == MAIN.thread ? MAIN : null;
    }

    public Thread getThread() {
        return Boolean.getBoolean("misatv.spider.playbackScanDialogs")
                ? thread : Thread.currentThread();
    }
}
