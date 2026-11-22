// colorport_udfpsd - fingerprint on the always-on display / screen off for the ColorOS port on Pixels.
//
// On a stock Pixel, SystemUI's doze code arms the sensor hub's low-power long-press sensor
// (com.google.sensor.long_press, wake-up, one-shot) while the screen dozes; when a finger rests on the
// fingerprint area it wakes the screen and tells the fingerprint service "finger down". ColorOS replaces that
// doze code with its own AOD, so the sensor is never armed. This daemon arms it and, on a trigger while the
// screen is not awake, sends KEY_WAKEUP and a touch at the reported position with the reported contact size
// through its own uinput touchscreen (fast, and the fingerprint HAL gets a real contact area).
// v28: uinput instead of the 'input' command (0.7 s late and no contact size -> partial reads).
//
// usage: colorport_udfpsd [x y [sensor_type [width height]]]
//   x y: fallback position (Pixel 8: 540 1745) if the sensor reports none; width/height: panel (1080 2400)
#include <android/log.h>
#include <android/looper.h>
#include <android/sensor.h>
#include <fcntl.h>
#include <linux/uinput.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/system_properties.h>
#include <time.h>
#include <unistd.h>

#define TAG "colorport_udfpsd"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

static int ufd = -1;

static void emit(int type, int code, int val) {
    struct input_event ie; memset(&ie, 0, sizeof ie);
    ie.type = type; ie.code = code; ie.value = val;
    if (write(ufd, &ie, sizeof ie) < 0) LOGE("uinput write failed");
}
static void syn(void) { emit(EV_SYN, SYN_REPORT, 0); }

static void absinfo(int code, int max) {
    struct uinput_abs_setup a; memset(&a, 0, sizeof a);
    a.code = code; a.absinfo.minimum = 0; a.absinfo.maximum = max;
    ioctl(ufd, UI_ABS_SETUP, &a);
}

static int uinput_open(int w, int h) {
    ufd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (ufd < 0) { LOGE("cannot open /dev/uinput"); return -1; }
    ioctl(ufd, UI_SET_EVBIT, EV_KEY); ioctl(ufd, UI_SET_KEYBIT, KEY_WAKEUP); ioctl(ufd, UI_SET_KEYBIT, BTN_TOUCH);
    ioctl(ufd, UI_SET_EVBIT, EV_ABS); ioctl(ufd, UI_SET_PROPBIT, INPUT_PROP_DIRECT);
    int codes[] = { ABS_MT_SLOT, ABS_MT_TRACKING_ID, ABS_MT_POSITION_X, ABS_MT_POSITION_Y, ABS_MT_TOUCH_MAJOR,
                    ABS_MT_TOUCH_MINOR, ABS_X, ABS_Y };
    for (unsigned i = 0; i < sizeof codes / sizeof *codes; i++) ioctl(ufd, UI_SET_ABSBIT, codes[i]);
    absinfo(ABS_MT_SLOT, 0); absinfo(ABS_MT_TRACKING_ID, 65535);
    absinfo(ABS_MT_POSITION_X, w - 1); absinfo(ABS_MT_POSITION_Y, h - 1);
    absinfo(ABS_X, w - 1); absinfo(ABS_Y, h - 1);
    absinfo(ABS_MT_TOUCH_MAJOR, w); absinfo(ABS_MT_TOUCH_MINOR, w);
    struct uinput_setup us; memset(&us, 0, sizeof us);
    us.id.bustype = BUS_VIRTUAL; us.id.vendor = 0x18d1; us.id.product = 0x4f50; us.id.version = 1;
    strcpy(us.name, "colorport-udfps");
    if (ioctl(ufd, UI_DEV_SETUP, &us) < 0 || ioctl(ufd, UI_DEV_CREATE) < 0) { LOGE("uinput setup failed"); return -1; }
    return 0;
}

static int awake(void) {
    char st[PROP_VALUE_MAX] = "";                    // DisplayPowerState: 1 off, 2 on, 3 doze, 4 doze suspend
    if (__system_property_get("debug.tracing.screen_state", st) > 0) return strcmp(st, "2") == 0;
    char line[256]; int r = 0;
    FILE *p = popen("dumpsys power | grep -m1 mWakefulness=", "r");
    if (!p) return 0;
    if (fgets(line, sizeof line, p) && strstr(line, "=Awake")) r = 1;
    pclose(p);
    return r;
}

static void press(int x, int y, int major, int minor, int hold_ms) {
    static int tid = 1;
    emit(EV_KEY, KEY_WAKEUP, 1); syn(); emit(EV_KEY, KEY_WAKEUP, 0); syn();
    usleep(120 * 1000);                              // screen + fingerprint overlay come up
    emit(EV_ABS, ABS_MT_SLOT, 0); emit(EV_ABS, ABS_MT_TRACKING_ID, tid++ & 0xffff);
    emit(EV_ABS, ABS_MT_POSITION_X, x); emit(EV_ABS, ABS_MT_POSITION_Y, y);
    emit(EV_ABS, ABS_MT_TOUCH_MAJOR, major); emit(EV_ABS, ABS_MT_TOUCH_MINOR, minor);
    emit(EV_ABS, ABS_X, x); emit(EV_ABS, ABS_Y, y); emit(EV_KEY, BTN_TOUCH, 1); syn();
    usleep(hold_ms * 1000);
    emit(EV_ABS, ABS_MT_TRACKING_ID, -1); emit(EV_KEY, BTN_TOUCH, 0); syn();
}

int main(int argc, char **argv) {
    int dx = argc > 2 ? atoi(argv[1]) : 540, dy = argc > 2 ? atoi(argv[2]) : 1745;
    int type = argc > 3 ? atoi(argv[3]) : 131085;
    int w = argc > 5 ? atoi(argv[4]) : 1080, h = argc > 5 ? atoi(argv[5]) : 2400;
    ASensorManager *m = ASensorManager_getInstanceForPackage("com.android.systemui");
    const ASensor *s = NULL;
    for (int tries = 0; m && !s && tries < 60; tries++) {
        s = ASensorManager_getDefaultSensorEx(m, type, true);
        if (!s) sleep(2);
    }
    if (!s) { LOGE("no wake-up sensor of type %d - exiting", type); return 0; }
    if (uinput_open(w, h) < 0) return 1;
    LOGI("using %s (type %d), fallback touch %d,%d, panel %dx%d", ASensor_getName(s), type, dx, dy, w, h);

    ALooper *looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
    ASensorEventQueue *q = ASensorManager_createEventQueue(m, looper, 1, NULL, NULL);
    if (!q) { LOGE("createEventQueue failed"); return 1; }
    // v42: when system_server (sensor service) restarts, the event queue's socket hangs up and pollOnce/getEvents
    // fail at once, every time -> the old loop spun one core at 100% until reboot. Exit instead: init restarts the
    // service (not oneshot) with a new sensor connection. Any other unexpected wake-up waits 100 ms.
    int fails = 0;
    for (;;) {
        if (ASensorEventQueue_registerSensor(q, s, 0, 0) < 0) {
            LOGE("arming failed"); if (++fails >= 3) { LOGE("sensor service gone - exiting for a restart"); return 1; }
            sleep(5); continue;
        }
        int r = ALooper_pollOnce(-1, NULL, NULL, NULL);
        if (r == ALOOPER_POLL_ERROR) { LOGE("looper error - exiting for a restart"); return 1; }
        if (r != 1) { usleep(100 * 1000); continue; }
        ASensorEvent ev[8]; ssize_t n; int hit = 0; float v[5] = {0};
        while ((n = ASensorEventQueue_getEvents(q, ev, 8)) > 0)
            for (ssize_t i = 0; i < n; i++)
                if (ev[i].type == type) { hit = 1; memcpy(v, ev[i].data, sizeof v); }
        if (n < 0 && n != -11 /* -EAGAIN: queue just empty */) {
            LOGE("sensor connection lost (%zd) - exiting for a restart", n); return 1;
        }
        fails = 0;
        ASensorEventQueue_disableSensor(q, s);                    // one-shot: re-armed at the loop top
        if (!hit) continue;
        // values: x, y, ?, touch major, touch minor (Pixel 8: "512 1794 3 253 211")
        int x = (v[0] > 0 && v[0] < w) ? (int)v[0] : dx, y = (v[1] > 0 && v[1] < h) ? (int)v[1] : dy;
        int major = (v[3] > 0 && v[3] < w) ? (int)v[3] : 200, minor = (v[4] > 0 && v[4] < w) ? (int)v[4] : 160;
        if (awake()) { LOGI("long press %d,%d while awake - normal fingerprint path", x, y); continue; }
        LOGI("long press %d,%d size %dx%d -> wake + touch", x, y, major, minor);
        press(x, y, major, minor, 700);
        usleep(400 * 1000);
    }
}
