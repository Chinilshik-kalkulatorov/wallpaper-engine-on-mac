// Two helpers that are shorter in C than in Swift. No engine source here: only calls of its interface.
#include "CWallpaperMachine.h"

#include <mach/mach.h>
#include <stdlib.h>

char *cwm_copy_backend_failure_reason(owe_scene_wallpaper *scene) {
    if (scene == NULL) return NULL;
    const size_t needed = owe_scene_wallpaper_backend_failure_reason(scene, NULL, 0);
    if (needed == 0) return NULL;
    char *text = calloc(needed + 1, 1);
    if (text == NULL) return NULL;
    owe_scene_wallpaper_backend_failure_reason(scene, text, needed + 1);
    return text;
}

uint64_t cwm_peak_physical_footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count) != KERN_SUCCESS) return 0;
    return (uint64_t)info.ledger_phys_footprint_peak;
}
