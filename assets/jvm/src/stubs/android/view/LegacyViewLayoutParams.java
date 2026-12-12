package android.view;

/**
 * Keeps the pre-QR View.getLayoutParams descriptor alongside Android's covariant descriptor.
 * The interface is package-private so this bridge does not become part of app-facing APIs.
 */
interface LegacyViewLayoutParams {
    View.LayoutParams getLayoutParams();
}
