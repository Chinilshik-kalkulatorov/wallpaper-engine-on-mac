// The C interface of the WallpaperMachine engine core as one module for the Swift host.
//
// The three headers come from vendor/_build/WallpaperMachine/dist/include/Engine, where
// engine/build-engine.sh installs them: the engine's own interface and the two headers our patches
// add. Nothing of the engine is copied into this package.
#ifndef CWALLPAPERMACHINE_H
#define CWALLPAPERMACHINE_H

#include "Platform/Apple/SceneWallpaperBindings.h"
#include "Platform/Apple/DriftglassOutput.h"
#include "Platform/Apple/DriftglassReport.h"

#ifdef __cplusplus
extern "C" {
#endif

/// The engine's explanation of why a scene is not drawn, as a string the caller frees with free().
/// NULL when there is none. (The engine's call wants a buffer and reports the length it needs.)
char *cwm_copy_backend_failure_reason(owe_scene_wallpaper *scene);

/// The peak physical footprint of this process so far, in bytes (ledger_phys_footprint_peak).
uint64_t cwm_peak_physical_footprint(void);

#ifdef __cplusplus
}
#endif

#endif
