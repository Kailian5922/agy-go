package io.github.kailian5922.agy_go.phone;

import android.view.Surface;

/**
 * Privileged Shizuku UserService interface adapted from iamr0s/Ruto-GLM (Apache-2.0)
 * providing virtual displays, system-level multi-display input injection, screenshots,
 * UI hierarchy dump, app launch on arbitrary displayId, and IME switching.
 */
interface IRutoControlService {
    void destroy() = 16777114;
    boolean isAlive() = 1;

    String listDisplaysJson() = 2;
    int createVirtualDisplay(String name, int width, int height, int densityDpi, in Surface surface) = 3;
    boolean setDisplaySurface(int displayId, in Surface surface) = 4;
    boolean releaseDisplay(int displayId) = 5;
    boolean isManagedDisplay(int displayId) = 6;

    byte[] captureDisplayJpeg(int displayId, int maxDim, int quality) = 7;
    String getForegroundPackage(int displayId) = 8;
    String dumpUiHierarchyXml(int displayId) = 9;

    boolean tap(float x, float y, long durationMs, int displayId) = 10;
    boolean doubleTap(float x, float y, int displayId) = 11;
    boolean longPress(float x, float y, long durationMs, int displayId) = 12;
    boolean swipe(float x1, float y1, float x2, float y2, long durationMs, int displayId) = 13;
    boolean pressKey(int keyCode, int displayId) = 14;
    boolean injectTouchMotion(float x, float y, int action, long downTime, int displayId) = 15;

    boolean launchActivityOnDisplay(String componentName, int displayId) = 16;
    String getDefaultIme() = 17;
    boolean setImeEnabled(String imeId, boolean enabled) = 18;
    boolean switchIme(String imeId) = 19;
    boolean inputAsciiText(String text, int displayId) = 20;
    boolean expandStatusBar(boolean quickSettings) = 21;
    String getLastError() = 22;
    boolean setDisplayImePolicy(int displayId, int imePolicy) = 23;
    boolean pasteTextViaClipboard(String text, boolean clearFirst, int displayId) = 24;
    String applyPackageKeepAlive(String packageName, int appUid, boolean disablePhantomProcKiller) = 25;
}
