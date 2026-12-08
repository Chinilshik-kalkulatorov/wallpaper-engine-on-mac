// Experiment E4: how does an IOSurface made by a scene host reach its client process?
//
// Not part of the package build. It uses the package's own transport file, so what is measured is
// the code that ships.
//
//   cd Packages/SceneHostKit
//   ../../tools/with-build-lock.sh clang -O1 -Wall -ISources/CSceneHostTransport/include \
//       Experiments/e4-rendezvous.c Sources/CSceneHostTransport/dg_transport.c \
//       -framework IOSurface -framework CoreFoundation -lbsm -o ../../vendor/_build/scenehost/e4
//   ../../vendor/_build/scenehost/e4 client mach 200      route 1: Mach port rendezvous
//   ../../vendor/_build/scenehost/e4 client global 200    route 3: global surface ids
//
// "client" registers a rendezvous name, starts this same binary as "host" with pipes on its
// standard input and output, and then asks for <rounds> surface pools. For each pool the host
// creates three IOSurfaces, writes a round-specific value into pixel (1,2) of each, and hands them
// over; the client looks them up, reads the pixel back and releases everything. At the end both
// sides print the number of Mach port names they hold before and after.
#include "dg_transport.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOSurface/IOSurface.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

#define POOL 3
#define WIDTH 64
#define HEIGHT 48

static void put_number(CFMutableDictionaryRef dictionary, CFStringRef key, int32_t value) {
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberSInt32Type, &value);
    CFDictionarySetValue(dictionary, key, number);
    CFRelease(number);
}

static IOSurfaceRef make_surface(int global) {
    CFMutableDictionaryRef properties = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                                                  &kCFTypeDictionaryValueCallBacks);
    put_number(properties, kIOSurfaceWidth, WIDTH);
    put_number(properties, kIOSurfaceHeight, HEIGHT);
    put_number(properties, kIOSurfaceBytesPerElement, 4);
    put_number(properties, kIOSurfacePixelFormat, 'BGRA');
    if (global) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CFDictionarySetValue(properties, kIOSurfaceIsGlobal, kCFBooleanTrue);
#pragma clang diagnostic pop
    }
    IOSurfaceRef surface = IOSurfaceCreate(properties);
    CFRelease(properties);
    return surface;
}

static uint32_t *pixel_address(IOSurfaceRef surface) {
    uint8_t *base = IOSurfaceGetBaseAddress(surface);
    return (uint32_t *)(base + 2 * IOSurfaceGetBytesPerRow(surface) + 1 * 4);
}

static uint32_t total_ports(void) {
    uint32_t total = 0;
    dg_port_counts(NULL, NULL, NULL, NULL, &total);
    return total;
}

static int host_main(const char *route, const char *name) {
    int global = strcmp(route, "global") == 0;
    uint32_t before = 0;
    char line[256];
    uint32_t round = 0;
    IOSurfaceRef kept[POOL] = { NULL, NULL, NULL };
    while (fgets(line, sizeof(line), stdin) != NULL) {
        if (strncmp(line, "next", 4) != 0) continue;
        for (int i = 0; i < POOL; i++) { if (kept[i]) { CFRelease(kept[i]); kept[i] = NULL; } }
        if (round == 1) before = total_ports();   // after the first round, so one-time set-up is not counted
        round++;
        mach_port_t ports[POOL];
        uint32_t ids[POOL];
        for (int i = 0; i < POOL; i++) {
            kept[i] = make_surface(global);
            if (kept[i] == NULL) { printf("error IOSurfaceCreate\n"); fflush(stdout); return 1; }
            IOSurfaceLock(kept[i], 0, NULL);
            *pixel_address(kept[i]) = 0xAB000000u + round * 16 + (uint32_t)i;
            IOSurfaceUnlock(kept[i], 0, NULL);
            ids[i] = IOSurfaceGetID(kept[i]);
            ports[i] = global ? MACH_PORT_NULL : IOSurfaceCreateMachPort(kept[i]);
        }
        if (global) {
            printf("ids %u %u %u\n", ids[0], ids[1], ids[2]);
        } else {
            kern_return_t result = dg_rendezvous_send(name, ports, POOL, round, WIDTH, HEIGHT, 2000);
            for (int i = 0; i < POOL; i++) dg_port_release(ports[i]);
            if (result != KERN_SUCCESS) {
                printf("error send %d %s\n", result, dg_error_string(result));
                fflush(stdout);
                return 1;
            }
            printf("sent %u\n", round);
        }
        fflush(stdout);
    }
    for (int i = 0; i < POOL; i++) { if (kept[i]) CFRelease(kept[i]); }
    fprintf(stderr, "host %d: %u rounds, port names after round 1: %u, at the end: %u\n",
            getpid(), round, before, total_ports());
    return 0;
}

static int client_main(const char *route, int rounds) {
    int global = strcmp(route, "global") == 0;
    char name[128];
    snprintf(name, sizeof(name), "dev.driftglass.e4.%d.%08x", getpid(), arc4random());
    mach_port_t receive = MACH_PORT_NULL;
    kern_return_t result = dg_rendezvous_check_in(name, &receive);
    printf("client %d: bootstrap_check_in(%s) = %d (%s)\n", getpid(), name, result, dg_error_string(result));
    if (result != KERN_SUCCESS && !global) return 1;

    char path[4096];
    uint32_t size = sizeof(path);
    if (_NSGetExecutablePath(path, &size) != 0) return 1;
    int to_host[2], from_host[2];
    if (pipe(to_host) != 0 || pipe(from_host) != 0) return 1;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, to_host[0], 0);
    posix_spawn_file_actions_adddup2(&actions, from_host[1], 1);
    posix_spawn_file_actions_addclose(&actions, to_host[1]);
    posix_spawn_file_actions_addclose(&actions, from_host[0]);
    char *arguments[] = { path, "host", (char *)route, name, NULL };
    pid_t child = 0;
    if (posix_spawn(&child, path, &actions, NULL, arguments, environ) != 0) { perror("posix_spawn"); return 1; }
    close(to_host[0]);
    close(from_host[1]);
    FILE *out = fdopen(to_host[1], "w");
    FILE *in = fdopen(from_host[0], "r");

    uint32_t before = 0;
    int failures = 0;
    char line[256];
    for (int round = 1; round <= rounds; round++) {
        if (round == 2) before = total_ports();
        fputs("next\n", out);
        fflush(out);
        if (fgets(line, sizeof(line), in) == NULL) { printf("host closed its output\n"); failures++; break; }
        IOSurfaceRef surfaces[POOL] = { NULL, NULL, NULL };
        if (global) {
            unsigned a = 0, b = 0, c = 0;
            if (sscanf(line, "ids %u %u %u", &a, &b, &c) != 3) { printf("unexpected: %s", line); failures++; break; }
            uint32_t ids[POOL] = { a, b, c };
            for (int i = 0; i < POOL; i++) surfaces[i] = IOSurfaceLookup(ids[i]);
        } else {
            if (strncmp(line, "sent", 4) != 0) { printf("unexpected: %s", line); failures++; break; }
            mach_port_t ports[DG_MAX_SURFACES];
            dg_surface_payload_t payload;
            int32_t sender = 0;
            result = dg_rendezvous_receive(receive, 2000, ports, &payload, &sender);
            if (result != KERN_SUCCESS) { printf("receive failed: %d %s\n", result, dg_error_string(result)); failures++; break; }
            if (sender != child || payload.count != POOL || payload.generation != (uint32_t)round
                || payload.width != WIDTH || payload.height != HEIGHT) {
                printf("round %d: bad message (sender %d, child %d, count %u, generation %u)\n",
                       round, sender, child, payload.count, payload.generation);
                failures++;
            }
            for (uint32_t i = 0; i < payload.count && i < POOL; i++) {
                surfaces[i] = IOSurfaceLookupFromMachPort(ports[i]);
                dg_port_release(ports[i]);
            }
        }
        for (int i = 0; i < POOL; i++) {
            if (surfaces[i] == NULL) { if (round == 1) printf("round %d: surface %d not found\n", round, i); failures++; continue; }
            IOSurfaceLock(surfaces[i], kIOSurfaceLockReadOnly, NULL);
            uint32_t value = *pixel_address(surfaces[i]);
            IOSurfaceUnlock(surfaces[i], kIOSurfaceLockReadOnly, NULL);
            if (value != 0xAB000000u + (uint32_t)round * 16 + (uint32_t)i) {
                printf("round %d: surface %d holds %08x\n", round, i, value);
                failures++;
            }
            CFRelease(surfaces[i]);
        }
    }
    uint32_t after = total_ports();
    fclose(out);     // the host sees end of input and exits
    int status = 0;
    waitpid(child, &status, 0);
    fclose(in);
    dg_rendezvous_close(receive);
    printf("client %d: route %s, %d rounds of %d surfaces, failures %d, port names after round 1: %u, at the end: %u, host exit %d\n",
           getpid(), route, rounds, POOL, failures, before, after, WEXITSTATUS(status));
    return failures == 0 ? 0 : 1;
}

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    if (argc >= 4 && strcmp(argv[1], "host") == 0) return host_main(argv[2], argv[3]);
    if (argc >= 3 && strcmp(argv[1], "client") == 0) return client_main(argv[2], argc >= 4 ? atoi(argv[3]) : 10);
    fprintf(stderr, "usage: e4 client <mach|global> [rounds]\n");
    return 64;
}
