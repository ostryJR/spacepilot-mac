// 3DconnexionClient.framework replacement: Phase 1 STUB.
//
// Purpose: find out whether an app (Autodesk Fusion in "Legacy" SpaceMouse mode, Blender, ...)
// loads a non-3Dconnexion framework from /Library/Frameworks and which API calls it makes, in which
// order and with which arguments. It logs every call and delivers no events.
//
// Clean-room (PLAN.md §3): function names, signatures, constants and calling conventions come from
// open-source *client* code: Blender intern/ghost/intern/GHOST_NDOFManagerCocoa.mm (GPL-2.0+) and
// FreeCAD src/Gui/3Dconnexion/GuiNativeEventMac.{h,cpp} (LGPL-2.0+). No 3Dconnexion code, headers
// or binaries were used.
//
// Log: ~/Library/Logs/spp-stub.log (override with $SPP_STUB_LOG), also mirrored to os_log.

#include <ctype.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <libproc.h>
#include <os/log.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#ifndef SPP_STUB_VERSION
#define SPP_STUB_VERSION "dev"
#endif

#define EXPORT __attribute__((visibility("default")))

typedef void (*ConnexionAddedHandlerProc)(uint32_t productID);
typedef void (*ConnexionRemovedHandlerProc)(uint32_t productID);
typedef void (*ConnexionMessageHandlerProc)(uint32_t productID, uint32_t messageType, void *messageArgument);

// Device ID reported for the '3did' control message: (vendor << 16) | product of the SpacePilot Pro.
#define SPP_DEVICE_ID ((int32_t)((0x046dU << 16) | 0xc629U))

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static char g_logpath[1024];
static char g_proc[256];
static uint16_t g_next_client = 1;
static ConnexionMessageHandlerProc g_message;
static ConnexionAddedHandlerProc g_added;
static ConnexionRemovedHandlerProc g_removed;

static void fourcc(uint32_t v, char out[24]) {
    unsigned char c[4] = {(unsigned char)(v >> 24), (unsigned char)(v >> 16), (unsigned char)(v >> 8), (unsigned char)v};
    if (isprint(c[0]) && isprint(c[1]) && isprint(c[2]) && isprint(c[3]))
        snprintf(out, 24, "'%c%c%c%c' (0x%08x)", c[0], c[1], c[2], c[3], v);
    else
        snprintf(out, 24, "0x%08x", v);
}

// Client names are Pascal strings in Blender ("\007blender"); some clients may pass C strings.
static void client_name(const uint8_t *name, char *out, size_t n) {
    if (!name) {
        snprintf(out, n, "(null)");
        return;
    }
    char buf[80];
    size_t j = 0;
    if (name[0] > 0 && name[0] < 64) {  // Pascal: length byte first
        for (size_t i = 1; i <= name[0] && name[i] && j + 1 < sizeof buf; i++) buf[j++] = isprint(name[i]) ? (char)name[i] : '?';
        buf[j] = 0;
        snprintf(out, n, "pascal \"%s\"", buf);
    } else {
        for (size_t i = 0; i < 63 && name[i] && j + 1 < sizeof buf; i++) buf[j++] = isprint(name[i]) ? (char)name[i] : '?';
        buf[j] = 0;
        snprintf(out, n, "cstring \"%s\"", buf);
    }
}

static void spp_log(const char *fmt, ...) {
    char line[2048];
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tm;
    localtime_r(&tv.tv_sec, &tm);
    int n = snprintf(line, sizeof line, "%04d-%02d-%02d %02d:%02d:%02d.%03d %s[%d] ", tm.tm_year + 1900, tm.tm_mon + 1,
                     tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, (int)(tv.tv_usec / 1000), g_proc, getpid());
    va_list ap;
    va_start(ap, fmt);
    n += vsnprintf(line + n, sizeof line - (size_t)n - 1, fmt, ap);
    va_end(ap);
    if (n > (int)sizeof line - 2) n = (int)sizeof line - 2;
    line[n++] = '\n';
    line[n] = 0;
    pthread_mutex_lock(&g_lock);
    int fd = open(g_logpath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        (void)!write(fd, line, (size_t)n);
        close(fd);
    }
    pthread_mutex_unlock(&g_lock);
    os_log(OS_LOG_DEFAULT, "spp-stub: %{public}s", line);
}

__attribute__((constructor)) static void spp_init(void) {
    const char *override = getenv("SPP_STUB_LOG");
    const char *home = getenv("HOME");
    if (override && *override)
        snprintf(g_logpath, sizeof g_logpath, "%s", override);
    else
        snprintf(g_logpath, sizeof g_logpath, "%s/Library/Logs/spp-stub.log", home ? home : "/tmp");
    if (proc_name(getpid(), g_proc, sizeof g_proc) <= 0) snprintf(g_proc, sizeof g_proc, "?");
    char exe[PROC_PIDPATHINFO_MAXSIZE] = "?";
    proc_pidpath(getpid(), exe, sizeof exe);
    Dl_info info = {0};
    dladdr((const void *)spp_init, &info);
    spp_log("LOADED spp stub %s into %s (image %s)", SPP_STUB_VERSION, exe, info.dli_fname ? info.dli_fname : "?");
}

__attribute__((destructor)) static void spp_fini(void) { spp_log("UNLOADED"); }

EXPORT int16_t SetConnexionHandlers(ConnexionMessageHandlerProc messageHandler, ConnexionAddedHandlerProc addedHandler,
                                    ConnexionRemovedHandlerProc removedHandler, bool useSeparateThread) {
    g_message = messageHandler;
    g_added = addedHandler;
    g_removed = removedHandler;
    spp_log("SetConnexionHandlers(message=%p, added=%p, removed=%p, separateThread=%d) -> 0", (void *)messageHandler,
            (void *)addedHandler, (void *)removedHandler, (int)useSeparateThread);
    return 0;
}

EXPORT int16_t InstallConnexionHandlers(ConnexionMessageHandlerProc messageHandler, ConnexionAddedHandlerProc addedHandler,
                                        ConnexionRemovedHandlerProc removedHandler) {
    g_message = messageHandler;
    g_added = addedHandler;
    g_removed = removedHandler;
    spp_log("InstallConnexionHandlers(message=%p, added=%p, removed=%p) -> 0", (void *)messageHandler,
            (void *)addedHandler, (void *)removedHandler);
    return 0;
}

EXPORT void CleanupConnexionHandlers(void) {
    spp_log("CleanupConnexionHandlers()");
    g_message = NULL;
    g_added = NULL;
    g_removed = NULL;
}

EXPORT uint16_t RegisterConnexionClient(uint32_t signature, uint8_t *name, uint16_t mode, uint32_t mask) {
    char sig[24], nm[128];
    fourcc(signature, sig);
    client_name(name, nm, sizeof nm);
    pthread_mutex_lock(&g_lock);
    uint16_t id = g_next_client++;
    pthread_mutex_unlock(&g_lock);
    spp_log("RegisterConnexionClient(signature=%s, name=%s, mode=%u, mask=0x%08x) -> clientID %u", sig, nm, mode, mask, id);
    return id;
}

EXPORT void SetConnexionClientMask(uint16_t clientID, uint32_t mask) {
    spp_log("SetConnexionClientMask(client=%u, mask=0x%08x)", clientID, mask);
}

EXPORT void SetConnexionClientButtonMask(uint16_t clientID, uint32_t buttonMask) {
    spp_log("SetConnexionClientButtonMask(client=%u, buttonMask=0x%08x)", clientID, buttonMask);
}

EXPORT void UnregisterConnexionClient(uint16_t clientID) { spp_log("UnregisterConnexionClient(client=%u)", clientID); }

static int16_t control(const char *fn, int client, uint32_t message, int32_t param, int32_t *result) {
    char msg[24];
    fourcc(message, msg);
    int32_t value = (message == 0x33646964 /* '3did' */) ? SPP_DEVICE_ID : 0;
    if (result) *result = value;
    if (client >= 0)
        spp_log("%s(client=%d, message=%s, param=%d, result=%p) -> 0, *result=0x%08x", fn, client, msg, param,
                (void *)result, (uint32_t)value);
    else
        spp_log("%s(message=%s, param=%d, result=%p) -> 0, *result=0x%08x", fn, msg, param, (void *)result, (uint32_t)value);
    return 0;
}

EXPORT int16_t ConnexionControl(uint32_t message, int32_t param, int32_t *result) {
    return control("ConnexionControl", -1, message, param, result);
}

EXPORT int16_t ConnexionClientControl(uint16_t clientID, uint32_t message, int32_t param, int32_t *result) {
    return control("ConnexionClientControl", clientID, message, param, result);
}

// The prefs struct layout isn't documented in any open-source client we use, so the stub never
// writes to it and reports an error instead.
EXPORT int16_t ConnexionGetCurrentDevicePrefs(uint32_t deviceID, void *prefs) {
    spp_log("ConnexionGetCurrentDevicePrefs(deviceID=0x%08x, prefs=%p) -> -1 (stub: not implemented)", deviceID, prefs);
    return -1;
}

EXPORT int16_t ConnexionSetButtonLabels(uint8_t *labels, uint16_t size) {
    char buf[200];
    size_t j = 0;
    for (size_t i = 0; labels && i < size && j + 1 < sizeof buf; i++) buf[j++] = isprint(labels[i]) ? (char)labels[i] : '.';
    buf[j] = 0;
    spp_log("ConnexionSetButtonLabels(labels=%p, size=%u) -> 0  first bytes: \"%s\"", (void *)labels, size, buf);
    return 0;
}
