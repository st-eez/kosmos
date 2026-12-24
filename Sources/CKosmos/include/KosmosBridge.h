#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <CoreFoundation/CoreFoundation.h>

// NULL when the query fails.
CFArrayRef kosmos_space_windows(uint64_t space) CF_RETURNS_RETAINED;
// Read-only Space membership for native fullscreen detection and open-row checks.
CFArrayRef kosmos_window_spaces(uint32_t window) CF_RETURNS_RETAINED;

// Inside the front app the key record alone leaves the key window as it was on macOS 27,
// so the caller raises the window with AXRaise first (docs/focus-paths.md).
bool kosmos_make_key(pid_t pid, uint32_t window);
// Inside the front app, from `keyWindow` to `window` without a raise, as yabai does: it keyed
// 40 of 40 with the window order kept (`kosmos-probe keying 20 in-place`, docs/focus-paths.md).
bool kosmos_make_key_in_place(pid_t pid, uint32_t window, uint32_t keyWindow);
bool kosmos_front_without_windows(pid_t pid);
// 0 on failure. About 1.6 us (docs/focus-paths.md).
pid_t kosmos_front_pid(void);
// A non-activating panel holds the key window while another process stays front. 0 on
// failure. 120 us at the median, 42 ms at most (docs/focus-follows-mouse.md).
pid_t kosmos_key_focus_pid(void);
