package android.widget;

import android.content.Context;
import android.graphics.Bitmap;
import android.view.View;

/** ImageView stub retaining the decoded QR bitmap for the Flutter dialog bridge. */
public class ImageView extends View {
    public enum ScaleType {
        FIT_XY, FIT_START, FIT_CENTER, FIT_END, CENTER, CENTER_CROP, CENTER_INSIDE, MATRIX
    }

    private Bitmap bitmap;
    private ScaleType scaleType = ScaleType.FIT_CENTER;

    public ImageView() {
        super();
    }

    public ImageView(Context context) {
        super(context);
    }

    public void setScaleType(ScaleType scaleType) {
        this.scaleType = scaleType;
    }

    public ScaleType getScaleType() {
        return scaleType;
    }

    public void setImageBitmap(Bitmap bitmap) {
        this.bitmap = bitmap;
    }

    public Bitmap getBitmap() {
        return bitmap;
    }

    public void setImageResource(int resourceId) {}
}
