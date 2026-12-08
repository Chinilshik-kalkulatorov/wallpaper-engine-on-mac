# Stand-in written for the Driftglass evaluation. Renderer/Engine/Dependencies/CMakeLists.txt line 7
# says find_package(argparse CONFIG REQUIRED), but no source file of the engine includes argparse
# (searched at commit a27c032). This empty package satisfies the configure step, so the Homebrew
# formula does not have to be installed.
set(argparse_FOUND TRUE)
