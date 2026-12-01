// fwtest: loads a 3DconnexionClient.framework and registers the way Autodesk Fusion does (observed in
// Phase 1: InstallConnexionHandlers with only a message handler, RegisterConnexionClient(0, name, 1,
// 0x3f00)). It then runs the main run loop and summarises what the handler receives.
// --buttons registers like Blender/FreeCAD instead (SetConnexionHandlers, mask 0x3fff, all buttons).
// Usage: fwtest FRAMEWORK_BINARY SECONDS [--buttons]
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#pragma pack(push, 2)
typedef struct {
    uint16_t version, client, command;
    int16_t param;
    int32_t value;
    uint64_t time;
    uint8_t report[8];
    uint16_t buttons8;
    int16_t axis[6];
    uint16_t address;
    uint32_t buttons;
} State;
#pragma pack(pop)

typedef void (*Msg)(uint32_t, uint32_t, void *);
static uint16_t g_id;
static unsigned long n_axis, n_buttons, n_other, n_offmain, n_wrongclient;
static int peak[6];
static uint32_t lastButtons;
static uint64_t first_t, last_t;

static void handler(uint32_t product, uint32_t type, void *arg) {
    (void)product;
    if (!pthread_main_np()) n_offmain++;
    if (type != 0x33645352u /* '3dSR' */) {
        n_other++;
        return;
    }
    State *s = arg;
    if (s->client != g_id) {
        n_wrongclient++;
        return;
    }
    if (!first_t) first_t = s->time;
    last_t = s->time;
    if (s->command == 3) {
        n_axis++;
        for (int i = 0; i < 6; i++)
            if (abs(s->axis[i]) > abs(peak[i])) peak[i] = s->axis[i];
    } else if (s->command == 2) {
        n_buttons++;
        if (s->buttons != lastButtons) printf("  buttons 0x%08x\n", s->buttons);
        lastButtons = s->buttons;
    }
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "usage: fwtest FRAMEWORK_BINARY SECONDS [--buttons]\n");
        return 2;
    }
    bool buttons = argc > 3 && !strcmp(argv[3], "--buttons");
    void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!h) {
        printf("dlopen failed: %s\n", dlerror());
        return 1;
    }
    int16_t (*install)(Msg, void *, void *) = (int16_t (*)(Msg, void *, void *))dlsym(h, "InstallConnexionHandlers");
    int16_t (*set)(Msg, void *, void *, bool) = (int16_t (*)(Msg, void *, void *, bool))dlsym(h, "SetConnexionHandlers");
    uint16_t (*reg)(uint32_t, uint8_t *, uint16_t, uint32_t) =
        (uint16_t (*)(uint32_t, uint8_t *, uint16_t, uint32_t))dlsym(h, "RegisterConnexionClient");
    void (*unreg)(uint16_t) = (void (*)(uint16_t))dlsym(h, "UnregisterConnexionClient");
    void (*cleanup)(void) = (void (*)(void))dlsym(h, "CleanupConnexionHandlers");
    if (!install || !set || !reg || !unreg || !cleanup) {
        printf("missing symbols\n");
        return 1;
    }
    if (buttons) {
        set(handler, NULL, NULL, false);
        g_id = reg('test', (uint8_t *)"\006fwtest", 1, 0x3fff);
    } else {
        install(handler, NULL, NULL);
        g_id = reg(0, (uint8_t *)"\006fwtest", 1, 0x3f00);
    }
    printf("registered as client %u (%s style); running %s s\n", g_id, buttons ? "Blender/FreeCAD" : "Fusion", argv[2]);
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, atof(argv[2]), false);
    unreg(g_id);
    cleanup();
    printf("axis events %lu, button events %lu, other %lu, off-main-thread %lu, wrong client %lu, span %llu ms\n", n_axis,
           n_buttons, n_other, n_offmain, n_wrongclient, (unsigned long long)(last_t - first_t));
    printf("peak axes: tx %+d ty %+d tz %+d rx %+d ry %+d rz %+d\n", peak[0], peak[1], peak[2], peak[3], peak[4], peak[5]);
    return (n_axis > 0 && n_offmain == 0 && n_wrongclient == 0) ? 0 : 1;
}
