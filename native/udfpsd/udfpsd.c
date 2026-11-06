// colorport_udfpsd - fingerprint on the always-on display / screen off for the ColorOS port on Pixels.
//
// On a stock Pixel, SystemUI's doze code arms the sensor hub's low-power long-press sensor
// (com.google.sensor.long_press, wake-up, one-shot) while the screen dozes; when a finger rests on the
// fingerprint area it wakes the screen and tells the fingerprint service "finger down". ColorOS replaces that
// doze code with its own AOD, so the sensor is never armed. This daemon arms it, and on a trigger (screen not
// awake) wakes the screen and sends a touch at the sensor position - the path that already works after a tap.
//
// usage: colorport_udfpsd [x y [sensor_type]]   (defaults: Pixel 8 sensor centre 540 1745, type 131085)
#include <android/log.h>
#include <android/looper.h>
#include <android/sensor.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define TAG "colorport_udfpsd"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

static int awake(void) {
    char line[256]; int r = 0;
    FILE *p = popen("dumpsys power | grep -m1 mWakefulness=", "r");
    if (!p) return 0;
    if (fgets(line, sizeof line, p) && strstr(line, "=Awake")) r = 1;
    pclose(p);
    return r;
}

static void run(const char *cmd) { if (system(cmd) != 0) LOGE("failed: %s", cmd); }

int main(int argc, char **argv) {
    int x = argc > 2 ? atoi(argv[1]) : 540, y = argc > 2 ? atoi(argv[2]) : 1745;
    int type = argc > 3 ? atoi(argv[3]) : 131085;
    ASensorManager *m = ASensorManager_getInstanceForPackage("com.android.systemui");
    const ASensor *s = NULL;
    for (int tries = 0; m && !s && tries < 60; tries++) {           // sensor service may still be starting
        s = ASensorManager_getDefaultSensorEx(m, type, true);
        if (!s) sleep(2);
    }
    if (!s) { LOGE("no wake-up sensor of type %d - exiting", type); return 0; }
    LOGI("using %s (type %d), touch at %d,%d", ASensor_getName(s), type, x, y);

    ALooper *looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
    ASensorEventQueue *q = ASensorManager_createEventQueue(m, looper, 1, NULL, NULL);
    if (!q) { LOGE("createEventQueue failed"); return 1; }
    char cmd[128];
    for (;;) {
        if (ASensorEventQueue_registerSensor(q, s, 0, 0) < 0) { LOGE("arming failed"); sleep(5); continue; }
        int ident = ALooper_pollOnce(-1, NULL, NULL, NULL);
        if (ident != 1) continue;
        ASensorEvent ev[8]; ssize_t n; int hit = 0;
        while ((n = ASensorEventQueue_getEvents(q, ev, 8)) > 0)
            for (ssize_t i = 0; i < n; i++) {
                if (ev[i].type != type) continue;
                LOGI("long press: %.0f %.0f %.0f %.0f %.0f", ev[i].data[0], ev[i].data[1], ev[i].data[2],
                     ev[i].data[3], ev[i].data[4]);
                hit = 1;
            }
        ASensorEventQueue_disableSensor(q, s);                        // one-shot: re-armed at the loop top
        if (!hit) continue;
        if (awake()) { LOGI("screen already awake - normal fingerprint path"); continue; }
        run("input keyevent KEYCODE_WAKEUP");
        usleep(250 * 1000);                                           // let the fingerprint overlay come up
        snprintf(cmd, sizeof cmd, "input touchscreen motionevent DOWN %d %d", x, y); run(cmd);
        usleep(900 * 1000);                                           // sensor captures while "pressed"
        snprintf(cmd, sizeof cmd, "input touchscreen motionevent UP %d %d", x, y); run(cmd);
        usleep(500 * 1000);
    }
}
