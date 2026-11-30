// stubtest: loads a 3DconnexionClient.framework the way open-source clients do (dlopen + dlsym,
// call order as in Blender's GHOST_NDOFManagerCocoa.mm) and exercises every exported function.
// Usage: stubtest [path/to/3DconnexionClient.framework/3DconnexionClient]
#include <dlfcn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>

typedef void (*Added)(uint32_t);
typedef void (*Removed)(uint32_t);
typedef void (*Message)(uint32_t, uint32_t, void *);

static void on_added(uint32_t id) { printf("  added handler called: %u\n", id); }
static void on_removed(uint32_t id) { printf("  removed handler called: %u\n", id); }
static void on_message(uint32_t id, uint32_t type, void *arg) { printf("  message %u type 0x%08x %p\n", id, type, arg); }

#define LOAD(type, name)                                              \
    __typeof__(type) name = (__typeof__(type))dlsym(h, #name);        \
    printf("dlsym %-32s %s\n", #name, name ? "ok" : "MISSING")

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "/Library/Frameworks/3DconnexionClient.framework/3DconnexionClient";
    void *h = dlopen(path, RTLD_LAZY | RTLD_LOCAL);
    if (!h) {
        printf("dlopen failed: %s\n", dlerror());
        return 1;
    }
    LOAD(int16_t (*)(Message, Added, Removed, bool), SetConnexionHandlers);
    LOAD(int16_t (*)(Message, Added, Removed), InstallConnexionHandlers);
    LOAD(void (*)(void), CleanupConnexionHandlers);
    LOAD(uint16_t (*)(uint32_t, uint8_t *, uint16_t, uint32_t), RegisterConnexionClient);
    LOAD(void (*)(uint16_t, uint32_t), SetConnexionClientMask);
    LOAD(void (*)(uint16_t, uint32_t), SetConnexionClientButtonMask);
    LOAD(void (*)(uint16_t), UnregisterConnexionClient);
    LOAD(int16_t (*)(uint32_t, int32_t, int32_t *), ConnexionControl);
    LOAD(int16_t (*)(uint16_t, uint32_t, int32_t, int32_t *), ConnexionClientControl);
    LOAD(int16_t (*)(uint32_t, void *), ConnexionGetCurrentDevicePrefs);
    LOAD(int16_t (*)(uint8_t *, uint16_t), ConnexionSetButtonLabels);
    if (!SetConnexionHandlers || !RegisterConnexionClient || !ConnexionClientControl) return 1;

    printf("SetConnexionHandlers -> %d\n", SetConnexionHandlers(on_message, on_added, on_removed, true));
    uint16_t id = RegisterConnexionClient('test', (uint8_t *)"\010stubtest", 1, 0x3f00);
    printf("RegisterConnexionClient -> %u\n", id);
    SetConnexionClientButtonMask(id, 0);
    SetConnexionClientMask(id, 0x3fff);
    int32_t result = -1;
    int16_t err = ConnexionClientControl(id, '3did', 0, &result);
    printf("ConnexionClientControl('3did') -> %d, result 0x%08x\n", err, (uint32_t)result);
    printf("ConnexionControl -> %d\n", ConnexionControl('3dxx', 7, &result));
    printf("ConnexionGetCurrentDevicePrefs -> %d\n", ConnexionGetCurrentDevicePrefs(0, NULL));
    printf("ConnexionSetButtonLabels -> %d\n", ConnexionSetButtonLabels((uint8_t *)"Fit\0Top\0", 8));
    UnregisterConnexionClient(id);
    CleanupConnexionHandlers();
    dlclose(h);
    return 0;
}
