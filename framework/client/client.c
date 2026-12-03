// 3DconnexionClient.framework replacement (Phase 3): delivers SpacePilot Pro motion from spp-daemon to
// apps that use the legacy 3Dconnexion client API (Autodesk Fusion in "Legacy" SpaceMouse mode).
//
// Clean-room (docs/clean-room.md): API names, signatures, constants, the device-state layout and message semantics
// come from open-source client code only: Blender intern/ghost/intern/GHOST_NDOFManagerCocoa.mm (GPL-2.0+)
// and FreeCAD src/Gui/3Dconnexion/GuiNativeEventMac.{h,cpp} (LGPL-2.0+). Plus our own Phase 1 observation of
// which calls Fusion makes (docs/phase1.md). No 3Dconnexion code, headers or binaries were used.
//
// Data path: spp-daemon (Unix socket, 32-byte "SPP1" messages, see daemon/IPC.swift) → reader thread here →
// ConnexionDeviceState → the app's message handler (main thread for InstallConnexionHandlers / when
// SetConnexionHandlers(..., useSeparateThread=false); our thread otherwise).
//
// Log: ~/Library/Logs/spp-framework.log ($SPP_FW_LOG overrides). $SPP_FW_TRACE=1 logs every delivery.
// $SPP_SOCKET overrides the daemon socket path (tests).

#include <ctype.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <os/log.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#ifndef SPP_FW_VERSION
#define SPP_FW_VERSION "dev"
#endif
#define EXPORT __attribute__((visibility("default")))

// ── API types (layout and values as used by open-source clients) ─────────────────────────────────────
typedef void (*ConnexionAddedHandlerProc)(uint32_t productID);
typedef void (*ConnexionRemovedHandlerProc)(uint32_t productID);
typedef void (*ConnexionMessageHandlerProc)(uint32_t productID, uint32_t messageType, void *messageArgument);

#define kMsgDeviceState 0x33645352u  /* '3dSR' */
#define kCtlGetDeviceID 0x33646964u  /* '3did' */
#define kCmdHandleButtons 2
#define kCmdHandleAxis 3
#define kMaskAxisAll 0x3f00u         /* one bit per axis: 0x0100 << axis index */
#define kMaskButtonsLow 0x00ffu

#pragma pack(push, 2)
typedef struct {
    uint16_t version;
    uint16_t client;
    uint16_t command;
    int16_t param;
    int32_t value;
    uint64_t time;
    uint8_t report[8];
    uint16_t buttons8;
    int16_t axis[6];  // TX TY TZ RX RY RZ (device frame: X right, Y toward the user, Z down)
    uint16_t address;
    uint32_t buttons;
} SppDeviceState;
#pragma pack(pop)
_Static_assert(sizeof(SppDeviceState) == 48, "device state must be 48 bytes (pack 2)");
_Static_assert(__builtin_offsetof(SppDeviceState, axis) == 30, "axis offset");

// Value written to .version. Neither open-source client checks it; if an app does and ignores us, this is
// the first knob to try (logged at register time).
#define SPP_STATE_VERSION 1
#define SPP_DEVICE_ID ((int32_t)((0x046dU << 16) | 0xc629U))

// ── state ─────────────────────────────────────────────────────────────────────────────────────────────
#define MAX_CLIENTS 8
typedef struct {
    bool used;
    uint16_t id;
    uint32_t signature;
    uint16_t mode;
    uint32_t mask;
    uint32_t buttonMask;
} Client;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static ConnexionMessageHandlerProc g_message;
static ConnexionAddedHandlerProc g_added;
static ConnexionRemovedHandlerProc g_removed;
static bool g_separateThread;
static Client g_clients[MAX_CLIENTS];
static uint16_t g_nextID = 1;

static int g_fd = -1;
static bool g_threadStarted;
static atomic_uint g_gen;  // bumped to stop the current reader thread
static bool g_trace;

// coalescing: at most one pending main-thread motion delivery per client
static SppDeviceState g_latest[MAX_CLIENTS];
static atomic_bool g_queued[MAX_CLIENTS];
static unsigned long g_delivered;

static char g_logpath[1024], g_proc[256], g_sockpath[200];

// ── logging ───────────────────────────────────────────────────────────────────────────────────────────
static pthread_mutex_t g_loglock = PTHREAD_MUTEX_INITIALIZER;
static void flog(const char *fmt, ...) {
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
    pthread_mutex_lock(&g_loglock);
    int fd = open(g_logpath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        (void)!write(fd, line, (size_t)n);
        close(fd);
    }
    pthread_mutex_unlock(&g_loglock);
    os_log(OS_LOG_DEFAULT, "spp-framework: %{public}s", line);
}

static void fourcc(uint32_t v, char out[24]) {
    unsigned char c[4] = {(unsigned char)(v >> 24), (unsigned char)(v >> 16), (unsigned char)(v >> 8), (unsigned char)v};
    if (isprint(c[0]) && isprint(c[1]) && isprint(c[2]) && isprint(c[3]))
        snprintf(out, 24, "'%c%c%c%c'", c[0], c[1], c[2], c[3]);
    else
        snprintf(out, 24, "0x%08x", v);
}

static void client_name(const uint8_t *name, char *out, size_t n) {
    char buf[80];
    size_t j = 0;
    if (!name) {
        snprintf(out, n, "(null)");
        return;
    }
    size_t start = (name[0] > 0 && name[0] < 64) ? 1 : 0, len = start ? name[0] : 63;
    for (size_t i = start; i < start + len && name[i] && j + 1 < sizeof buf; i++) buf[j++] = isprint(name[i]) ? (char)name[i] : '?';
    buf[j] = 0;
    snprintf(out, n, "\"%s\"", buf);
}

__attribute__((constructor)) static void spp_init(void) {
    const char *home = getenv("HOME"), *lp = getenv("SPP_FW_LOG"), *sp = getenv("SPP_SOCKET");
    snprintf(g_logpath, sizeof g_logpath, "%s", (lp && *lp) ? lp : "");
    if (!g_logpath[0]) snprintf(g_logpath, sizeof g_logpath, "%s/Library/Logs/spp-framework.log", home ? home : "/tmp");
    if (sp && *sp)
        snprintf(g_sockpath, sizeof g_sockpath, "%s", sp);
    else
        snprintf(g_sockpath, sizeof g_sockpath, "%s/Library/Application Support/spp/daemon.sock", home ? home : "/tmp");
    g_trace = getenv("SPP_FW_TRACE") != NULL;
    if (proc_name(getpid(), g_proc, sizeof g_proc) <= 0) snprintf(g_proc, sizeof g_proc, "?");
    flog("LOADED spacepilot-mac framework %s (socket %s)", SPP_FW_VERSION, g_sockpath);
}

// ── delivery ──────────────────────────────────────────────────────────────────────────────────────────
static uint64_t now_ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000ULL; }

typedef struct {
    int slot;           // >= 0: coalesced motion for this client slot; -1: one-off message in `state`
    SppDeviceState state;
} Delivery;

static void call_handler(SppDeviceState *s) {
    pthread_mutex_lock(&g_lock);
    ConnexionMessageHandlerProc h = g_message;
    pthread_mutex_unlock(&g_lock);
    if (!h) return;
    h(0, kMsgDeviceState, s);
    g_delivered++;
    if (g_trace)
        flog("delivered cmd %u to client %u axes [%d %d %d %d %d %d] buttons 0x%08x", s->command, s->client, s->axis[0],
             s->axis[1], s->axis[2], s->axis[3], s->axis[4], s->axis[5], s->buttons);
}

static void main_thread_deliver(void *ctx) {
    Delivery *d = ctx;
    if (d->slot >= 0) {
        pthread_mutex_lock(&g_lock);
        SppDeviceState s = g_latest[d->slot];
        atomic_store(&g_queued[d->slot], false);
        pthread_mutex_unlock(&g_lock);
        call_handler(&s);
    } else {
        call_handler(&d->state);
    }
    free(d);
}

static void deliver(int slot, const SppDeviceState *s, bool coalesce) {
    if (g_separateThread) {
        SppDeviceState copy = *s;
        call_handler(&copy);
        return;
    }
    Delivery *d = calloc(1, sizeof *d);
    if (!d) return;
    if (coalesce) {
        pthread_mutex_lock(&g_lock);
        g_latest[slot] = *s;
        bool already = atomic_exchange(&g_queued[slot], true);
        pthread_mutex_unlock(&g_lock);
        if (already) {  // a delivery is already queued; it will pick up the latest state
            free(d);
            return;
        }
        d->slot = slot;
    } else {
        d->slot = -1;
        d->state = *s;
    }
    dispatch_async_f(dispatch_get_main_queue(), d, main_thread_deliver);
}

static void handle_message(const uint8_t *m) {
    uint32_t magic = (uint32_t)m[0] | (uint32_t)m[1] << 8 | (uint32_t)m[2] << 16 | (uint32_t)m[3] << 24;
    if (magic != 0x31505053u) return;
    uint16_t type = (uint16_t)(m[4] | m[5] << 8);
    int16_t axes[6];
    for (int i = 0; i < 6; i++) axes[i] = (int16_t)(m[8 + 2 * i] | m[9 + 2 * i] << 8);
    uint32_t buttons = (uint32_t)m[20] | (uint32_t)m[21] << 8 | (uint32_t)m[22] << 16 | (uint32_t)m[23] << 24;

    pthread_mutex_lock(&g_lock);
    Client cl[MAX_CLIENTS];
    memcpy(cl, g_clients, sizeof cl);
    pthread_mutex_unlock(&g_lock);

    for (int k = 0; k < MAX_CLIENTS; k++) {
        if (!cl[k].used) continue;
        SppDeviceState s;
        memset(&s, 0, sizeof s);
        s.version = SPP_STATE_VERSION;
        s.client = cl[k].id;
        s.time = now_ms();
        s.buttons = buttons & cl[k].buttonMask;
        if (type == 1) {
            if (!(cl[k].mask & kMaskAxisAll)) continue;
            s.command = kCmdHandleAxis;
            for (int i = 0; i < 6; i++) s.axis[i] = (cl[k].mask & (0x100u << i)) ? axes[i] : 0;
            deliver(k, &s, true);
        } else if (type == 2) {
            if (!cl[k].buttonMask) continue;  // e.g. Fusion: mask 0x3f00, no button mask → no button events
            s.command = kCmdHandleButtons;
            deliver(k, &s, false);
        }
    }
}

// ── daemon connection (reader thread) ─────────────────────────────────────────────────────────────────
static int connect_daemon(void) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    struct sockaddr_un a;
    memset(&a, 0, sizeof a);
    a.sun_family = AF_UNIX;
    snprintf(a.sun_path, sizeof a.sun_path, "%s", g_sockpath);
    if (connect(fd, (struct sockaddr *)&a, sizeof a) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

static void *reader(void *arg) {
    const unsigned gen = (unsigned)(uintptr_t)arg;
#define ALIVE (atomic_load(&g_gen) == gen)
    pthread_setname_np("spp-framework-reader");
    bool warned = false;
    while (ALIVE) {
        int fd = connect_daemon();
        if (fd < 0) {
            if (!warned) flog("daemon not reachable at %s (%s); retrying every 2 s", g_sockpath, strerror(errno));
            warned = true;
            sleep(2);
            continue;
        }
        warned = false;
        pthread_mutex_lock(&g_lock);
        g_fd = fd;
        pthread_mutex_unlock(&g_lock);
        flog("connected to spp-daemon");
        uint8_t m[32];
        size_t have = 0;
        unsigned long msgs = 0;
        while (ALIVE) {
            ssize_t n = read(fd, m + have, sizeof m - have);
            if (n <= 0) break;
            have += (size_t)n;
            if (have < sizeof m) continue;
            have = 0;
            if (msgs++ == 0) flog("first message from daemon");
            handle_message(m);
        }
        pthread_mutex_lock(&g_lock);
        if (g_fd == fd) g_fd = -1;   /* a newer reader may already own g_fd */
        pthread_mutex_unlock(&g_lock);
        close(fd);
        flog("disconnected from spp-daemon after %lu messages (%lu deliveries so far)", msgs, g_delivered);
        if (ALIVE) sleep(1);
    }
    return NULL;
}

static void start_reader(void) {
    pthread_mutex_lock(&g_lock);
    bool start = !g_threadStarted;
    g_threadStarted = true;
    pthread_mutex_unlock(&g_lock);
    if (!start) return;

    pthread_t t;
    pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    if (pthread_create(&t, &at, reader, (void *)(uintptr_t)atomic_load(&g_gen)) != 0) {
        flog("cannot start reader thread");
        g_threadStarted = false;
    }
    pthread_attr_destroy(&at);
}

static void stop_reader(void) {
    atomic_fetch_add(&g_gen, 1);
    pthread_mutex_lock(&g_lock);
    if (g_fd >= 0) shutdown(g_fd, SHUT_RDWR);  // unblocks read(); the thread closes the fd and exits
    g_threadStarted = false;
    pthread_mutex_unlock(&g_lock);
}

// ── exported API ──────────────────────────────────────────────────────────────────────────────────────
static int16_t set_handlers(const char *fn, ConnexionMessageHandlerProc m, ConnexionAddedHandlerProc a,
                            ConnexionRemovedHandlerProc r, bool separate) {
    pthread_mutex_lock(&g_lock);
    g_message = m;
    g_added = a;
    g_removed = r;
    g_separateThread = separate;
    pthread_mutex_unlock(&g_lock);
    flog("%s(message=%p, added=%p, removed=%p) delivery on %s thread", fn, (void *)m, (void *)a, (void *)r,
         separate ? "our" : "main");
    return 0;
}

EXPORT int16_t SetConnexionHandlers(ConnexionMessageHandlerProc m, ConnexionAddedHandlerProc a,
                                    ConnexionRemovedHandlerProc r, bool useSeparateThread) {
    return set_handlers("SetConnexionHandlers", m, a, r, useSeparateThread);
}

EXPORT int16_t InstallConnexionHandlers(ConnexionMessageHandlerProc m, ConnexionAddedHandlerProc a,
                                        ConnexionRemovedHandlerProc r) {
    return set_handlers("InstallConnexionHandlers", m, a, r, false);
}

EXPORT void CleanupConnexionHandlers(void) {
    stop_reader();
    pthread_mutex_lock(&g_lock);
    g_message = NULL;
    g_added = NULL;
    g_removed = NULL;
    memset(g_clients, 0, sizeof g_clients);
    pthread_mutex_unlock(&g_lock);
    flog("CleanupConnexionHandlers() after %lu deliveries", g_delivered);
}

EXPORT uint16_t RegisterConnexionClient(uint32_t signature, uint8_t *name, uint16_t mode, uint32_t mask) {
    char sig[24], nm[100];
    fourcc(signature, sig);
    client_name(name, nm, sizeof nm);
    pthread_mutex_lock(&g_lock);
    int slot = -1;
    for (int k = 0; k < MAX_CLIENTS; k++)
        if (!g_clients[k].used) {
            slot = k;
            break;
        }
    uint16_t id = 0;
    if (slot >= 0) {
        id = g_nextID++;
        g_clients[slot] = (Client){.used = true, .id = id, .signature = signature, .mode = mode, .mask = mask,
                                   .buttonMask = (mask & kMaskButtonsLow) ? 0xffffffffu : 0};
    }
    pthread_mutex_unlock(&g_lock);
    flog("RegisterConnexionClient(signature=%s, name=%s, mode=%u, mask=0x%08x) -> %u (state version %d)", sig, nm, mode,
         mask, id, SPP_STATE_VERSION);
    if (id) start_reader();
    return id;
}

EXPORT void SetConnexionClientMask(uint16_t clientID, uint32_t mask) {
    pthread_mutex_lock(&g_lock);
    for (int k = 0; k < MAX_CLIENTS; k++)
        if (g_clients[k].used && g_clients[k].id == clientID) g_clients[k].mask = mask;
    pthread_mutex_unlock(&g_lock);
    flog("SetConnexionClientMask(client=%u, mask=0x%08x)", clientID, mask);
}

EXPORT void SetConnexionClientButtonMask(uint16_t clientID, uint32_t buttonMask) {
    pthread_mutex_lock(&g_lock);
    for (int k = 0; k < MAX_CLIENTS; k++)
        if (g_clients[k].used && g_clients[k].id == clientID) g_clients[k].buttonMask = buttonMask;
    pthread_mutex_unlock(&g_lock);
    flog("SetConnexionClientButtonMask(client=%u, buttonMask=0x%08x)", clientID, buttonMask);
}

EXPORT void UnregisterConnexionClient(uint16_t clientID) {
    bool any = false;
    pthread_mutex_lock(&g_lock);
    for (int k = 0; k < MAX_CLIENTS; k++) {
        if (g_clients[k].used && g_clients[k].id == clientID) g_clients[k].used = false;
        any |= g_clients[k].used;
    }
    pthread_mutex_unlock(&g_lock);
    flog("UnregisterConnexionClient(client=%u)", clientID);
    if (!any) stop_reader();
}

static int16_t control(const char *fn, int client, uint32_t message, int32_t param, int32_t *result) {
    char msg[24];
    fourcc(message, msg);
    int32_t value = (message == kCtlGetDeviceID) ? SPP_DEVICE_ID : 0;
    if (result) *result = value;
    flog("%s(client=%d, message=%s, param=%d) -> 0, *result=0x%08x", fn, client, msg, param, (uint32_t)value);
    return 0;
}

EXPORT int16_t ConnexionControl(uint32_t message, int32_t param, int32_t *result) {
    return control("ConnexionControl", -1, message, param, result);
}

EXPORT int16_t ConnexionClientControl(uint16_t clientID, uint32_t message, int32_t param, int32_t *result) {
    return control("ConnexionClientControl", clientID, message, param, result);
}

EXPORT int16_t ConnexionGetCurrentDevicePrefs(uint32_t deviceID, void *prefs) {
    flog("ConnexionGetCurrentDevicePrefs(deviceID=0x%08x, prefs=%p) -> -1 (not supported)", deviceID, prefs);
    return -1;
}

EXPORT int16_t ConnexionSetButtonLabels(uint8_t *labels, uint16_t size) {
    flog("ConnexionSetButtonLabels(size=%u) -> 0 (ignored)", size);
    (void)labels;
    return 0;
}
